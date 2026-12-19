import Foundation

/// WebKit can play local media but fetch() rejects file URLs. Supply only a
/// declared web project's adjacent spectrum data, without a native file bridge.
enum LocalSpectrum {
    static let byteLimit = 4 * 1024 * 1024

    static func script(page: URL, root: URL) async -> String? {
        await Task.detached(priority: .userInitiated) {
            guard page.isFileURL, root.isFileURL,
                  let project = try? WallpaperProject(folder: root), project.type == "web",
                  let entry = project.entry,
                  let url = try? WallpaperProject.file(in: root, named: entry),
                  url.standardizedFileURL == page.standardizedFileURL else { return nil }
            let path = (entry as NSString).deletingLastPathComponent
            let name = (path as NSString).appendingPathComponent("spectrum.bin")
            guard let file = try? WallpaperProject.file(in: root, named: name),
                  let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize,
                  (1...byteLimit).contains(size), let handle = try? FileHandle(forReadingFrom: file)
            else { return nil }
            defer { try? handle.close() }
            guard let data = try? handle.read(upToCount: size), data.count == size,
                  let encodedURL = try? JSONEncoder().encode(page.absoluteString) else { return nil }
            // Only a JSON string and the base64 alphabet enter this script.
            return #"""
            (() => {
              if (location.href !== \#(String(decoding: encodedURL, as: UTF8.self))) return;
              const nativeFetch = window.fetch;
              const encoded = '\#(data.base64EncodedString())';
              window.fetch = function(resource, ...args) {
                if (args.length || (resource !== 'spectrum.bin' && resource !== './spectrum.bin'))
                  return nativeFetch.call(this, resource, ...args);
                const bytes = Uint8Array.fromBase64 ? Uint8Array.fromBase64(encoded)
                  : Uint8Array.from(atob(encoded), c => c.charCodeAt(0));
                return Promise.resolve(new Response(bytes, {headers: {'Content-Type':'application/octet-stream'}}));
              };
              \#(drawingScript)
            })();
            """#
        }.value
    }

    static let drawingScript = #"""
    // A 2D audio visualizer can request hundreds of Gaussian blurs per frame.
    // Cache only diffuse masks. Each original foreground stroke still uses the
    // author's path, gradient, subpixel position, transform and global alpha.
    const getContext = HTMLCanvasElement.prototype.getContext;
    function restore() {
      if (HTMLCanvasElement.prototype.getContext === watch) HTMLCanvasElement.prototype.getContext = getContext;
    }
    function watch(type, ...args) {
      const context = getContext.call(this, type, ...args);
      if (type === '2d' && context && this.id === 'spectrum') {
        restore();
        optimize(context);
      }
      return context;
    }
    HTMLCanvasElement.prototype.getContext = watch;
    document.addEventListener('DOMContentLoaded', restore, {once: true});

    function optimize(ctx) {
      const atlas = document.createElement('canvas');
      atlas.width = 1024;
      atlas.height = 768;
      const mask = getContext.call(atlas, '2d');
      if (!mask) return;
      const entries = new Map();
      let left = 0, top = 0, shelf = 0;
      function shadow(blur, color, width, length) {
        const key = [blur, color, width, length].join('|');
        const found = entries.get(key);
        if (found) return found;
        // Variable-size rows in a fixed 3 MiB RGBA surface. Fall back to normal
        // rendering on overflow, including large canvases and frequent resizes.
        const pad = Math.ceil(1.6 * blur + width / 2 + 2);
        const w = pad * 2, h = w + length;
        if (w > atlas.width || h > atlas.height) return;
        if (left + w > atlas.width) { top += shelf; left = 0; shelf = 0; }
        if (top + h > atlas.height || entries.size >= 1024) return;
        const tile = {left, top, w, h, pad};
        mask.save();
        mask.beginPath();
        mask.rect(left, top, w, h);
        mask.clip();
        mask.lineCap = 'round';
        mask.lineWidth = width;
        mask.shadowBlur = blur;
        mask.shadowColor = color;
        // Clip out the source line and retain its offset shadow alone.
        mask.shadowOffsetX = w;
        mask.beginPath();
        mask.moveTo(left - pad, top + pad);
        mask.lineTo(left - pad, top + pad + length);
        mask.stroke();
        mask.restore();
        entries.set(key, tile);
        left += w;
        shelf = Math.max(shelf, h);
        return tile;
      }

      // A translucent stop changes the mask. Only accelerate known opaque ramps.
      const gradients = new WeakSet();
      const linear = ctx.createLinearGradient;
      ctx.createLinearGradient = function(...args) {
        const g = linear.apply(this, args), add = g.addColorStop;
        let opaque = true;
        g.addColorStop = function(offset, color) {
          add.call(this, offset, color);
          opaque = opaque && /^#([0-9a-f]{3}|[0-9a-f]{6})$/i.test(color);
          if (opaque) gradients.add(g); else gradients.delete(g);
        };
        return g;
      };

      // Recognize exactly beginPath, moveTo, lineTo, stroke. All other paths,
      // transforms and compositing modes pass straight through to WebKit.
      const begin = ctx.beginPath, move = ctx.moveTo, line = ctx.lineTo, stroke = ctx.stroke;
      let state = -1, x, y, dy;
      for (const op of ['arc','arcTo','ellipse','rect','roundRect','bezierCurveTo',
                        'quadraticCurveTo','closePath','reset','scale','rotate','translate',
                        'transform','resetTransform','setTransform','restore']) {
        const original = ctx[op];
        if (original) ctx[op] = function(...args) { state = -1; return original.apply(this, args); };
      }
      ctx.beginPath = function() { state = 0; return begin.call(this); };
      ctx.moveTo = function(u, v) {
        state = state === 0 ? 1 : -1; x = u; y = v;
        return move.call(this, u, v);
      };
      ctx.lineTo = function(u, v) {
        state = state === 1 && x === u ? 2 : -1; dy = v - y;
        return line.call(this, u, v);
      };
      ctx.stroke = function(...args) {
        if (this !== ctx || state !== 2 || args.length || this.shadowBlur < 1 ||
            !Number.isFinite(x) || !Number.isFinite(y) || !Number.isFinite(dy) ||
            !gradients.has(this.strokeStyle) || this.lineCap !== 'round' ||
            this.globalCompositeOperation !== 'source-over' || this.getLineDash().length ||
            this.shadowOffsetX || this.shadowOffsetY || (this.filter && this.filter !== 'none'))
          return stroke.apply(this, args);
        const t = this.getTransform(), scale = t.a;
        if (t.b || t.c || t.d !== scale || !(scale > 0) || dy === 0)
          return stroke.call(this);
        const color = this.shadowColor;
        // Away from both round caps a vertical bar has a uniform shadow.
        // Store that region only once, with a pad on each side of the caps.
        const width = this.lineWidth * scale, blur = this.shadowBlur;
        const length = Math.max(1, Math.round(Math.abs(dy) * scale));
        const middle = 2 * Math.ceil(1.6 * blur + width / 2 + 2);
        const tile = shadow(blur, color, width, Math.min(length, middle + 2));
        if (!tile) return stroke.call(this);
        const {left, top, w, h, pad} = tile;
        this.shadowColor = 'transparent';
        try {
          const u = x - pad / scale, v = y + Math.min(dy, 0) - pad / scale;
          if (length <= middle + 2) {
            this.drawImage(atlas, left, top, w, h, u, v, w / scale, h / scale);
          } else {
            const gap = length - middle;
            this.drawImage(atlas, left, top, w, middle, u, v, w / scale, middle / scale);
            this.drawImage(atlas, left, top + middle, w, 2, u, v + middle / scale, w / scale, gap / scale);
            this.drawImage(atlas, left, top + middle + 2, w, middle, u, v + length / scale, w / scale, middle / scale);
          }
          stroke.call(this);
        } finally {
          this.shadowColor = color;
        }
      };
    }
    """#
}
