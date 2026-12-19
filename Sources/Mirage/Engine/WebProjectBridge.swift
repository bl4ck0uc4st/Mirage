import Foundation

/// Compatibility for Wallpaper Engine web projects. No native objects or file access are
/// exposed to the page. Project data is passed separately as JSON, never as executable text.
enum WebProjectBridge {
    /// WebKit can leave a looping local WebM at its duration with paused and ended
    /// both false. Give normal looping first chance. Seek only that video if it
    /// is still stuck, without reloading the page or interrupting other media.
    static let webMLoopScript = #"""
    (() => {
      const pending = new WeakSet();
      function playing(video) {
        return video.isConnected && video.loop && !video.paused && !video.seeking &&
               !video.error && video.playbackRate > 0 && video.duration > 0 &&
               Number.isFinite(video.duration);
      }
      function check(event) {
        const video = event.target;
        if (!(video instanceof HTMLVideoElement) || pending.has(video) || !playing(video)) return;
        const remaining = (video.duration - video.currentTime) / video.playbackRate;
        if (remaining > 0.6) return;
        const source = video.currentSrc;
        if (!/^file:\/\/[^?#]*\.webm(?:[?#]|$)/i.test(source)) return;
        pending.add(video);
        setTimeout(() => {
          pending.delete(video);
          if (playing(video) && video.currentSrc === source &&
              video.currentTime >= video.duration - 0.001) {
            video.currentTime = 0;
          }
        }, Math.max(0, remaining * 1000) + 100);
      }
      document.addEventListener('timeupdate', check, true);
      document.addEventListener('playing', check, true);
    })();
    """#

    static func properties(at root: URL) async -> String? {
        await Task.detached(priority: .userInitiated) {
            guard let project = try? WallpaperProject(folder: root), project.type == "web",
                  let data = try? JSONSerialization.data(withJSONObject: project.properties) else { return nil }
            return String(data: data, encoding: .utf8)
        }.value
    }

    static func overrides(_ toggles: [ProjectToggle]) -> [String: Bool] {
        toggles.reduce(into: [:]) { $0[$1.id] = $1.enabled }
    }

    static func overrides(for options: PlaybackOptions) -> [String: Any] {
        var values: [String: Any] = overrides(options.projectToggles)
        if let settings = options.cyberDeck {
            values.merge(settings.overrides) { _, setting in setting }
        }
        return values
    }

    /// Start silent, including media created with new Audio() before the document finishes.
    /// Keep the author's mix separate from Mirage's master fader.
    static let audioScript = #"""
    (() => {
      let master = 0;
      const media = new Set(), levels = new WeakMap(), buses = new Set();
      const cleanup = new FinalizationRegistry(({set, ref}) => set.delete(ref));
      function track(set, value) {
        const ref = new WeakRef(value);
        set.add(ref);
        cleanup.register(value, {set, ref});
      }
      const proto = HTMLMediaElement.prototype;
      const volume = Object.getOwnPropertyDescriptor(proto, 'volume');
      function watch(element) {
        if (!levels.has(element)) {
          levels.set(element, volume.get.call(element));
          track(media, element);
        }
        volume.set.call(element, levels.get(element) * master);
      }
      Object.defineProperty(proto, 'volume', {
        configurable: true, enumerable: volume.enumerable,
        get() { return levels.get(this) ?? volume.get.call(this); },
        set(value) {
          const level = Number(value);
          if (!(level >= 0 && level <= 1)) return volume.set.call(this, value);
          if (!levels.has(this)) track(media, this);
          levels.set(this, level);
          volume.set.call(this, level * master);
        }
      });
      const nativePlay = proto.play;
      proto.play = function(...args) {
        watch(this);
        return nativePlay.apply(this, args);
      };
      document.addEventListener('play', e => {
        if (e.target instanceof HTMLMediaElement) watch(e.target);
      }, true);
      // A gain node per active Web Audio context controls projects using synthesized sound.
      if (window.AudioNode && window.AudioContext) {
        const mixers = new WeakMap();
        const connect = AudioNode.prototype.connect, disconnect = AudioNode.prototype.disconnect;
        AudioNode.prototype.connect = function(target, ...args) {
          const context = this.context;
          if (context instanceof AudioContext && target === context.destination) {
            let mixer = mixers.get(context);
            if (!mixer) {
              mixer = context.createGain();
              mixer.gain.value = master;
              connect.call(mixer, target);
              mixers.set(context, mixer);
              track(buses, mixer);
            }
            connect.call(this, mixer, ...args);
            return target;
          }
          return connect.call(this, target, ...args);
        };
        AudioNode.prototype.disconnect = function(...args) {
          if (args[0] === this.context.destination && mixers.has(this.context)) {
            args[0] = mixers.get(this.context);
          }
          return disconnect.apply(this, args);
        };
      }
      function adjust(list, apply) {
        for (const ref of list) {
          const item = ref.deref();
          if (item) apply(item); else list.delete(ref);
        }
      }
      function setVolume(value) {
        master = Math.min(1, Math.max(0, value));
        adjust(media, watch);
        adjust(buses, bus => { bus.gain.value = master; });
        for (let i = 0; i < window.frames.length; i++) {
          window.frames[i].postMessage({mirageVolume: master}, '*');
        }
      }
      window.__mirageSetVolume = setVolume;
      if (parent !== window) {
        addEventListener('message', event => {
          if (event.source === parent && typeof event.data?.mirageVolume === 'number') {
            setVolume(event.data.mirageVolume);
          }
        });
      }
      document.addEventListener('load', e => {
        if (e.target instanceof HTMLIFrameElement) e.target.contentWindow?.postMessage({mirageVolume: master}, '*');
      }, true);
    })();
    """#

    /// A web project may register a visualizer unconditionally. No system audio is captured.
    static let projectScript = #"""
    (() => {
      window.wallpaperRegisterAudioListener ??= () => {};
      const invoke = (key, value) => {
        try { window.wallpaperPropertyListener?.[key]?.(value); }
        catch (error) { console.warn('Mirage', key, error); }
      };
      let fields = {}, paused = false;
      window.__mirageProject = {
        configure(json, overrides, fps) {
          fields = JSON.parse(json);
          for (const [key, value] of Object.entries(overrides)) {
            if (Object.hasOwn(fields, key)) fields[key].value = value;
          }
          invoke('applyGeneralProperties', {fps, language: navigator.language.toLowerCase()});
          invoke('applyUserProperties', fields);
        },
        change(overrides) {
          const changed = {};
          for (const [key, value] of Object.entries(overrides)) {
            if (!Object.hasOwn(fields, key) || fields[key].value === value) continue;
            fields[key].value = value;
            changed[key] = fields[key];
          }
          if (Object.keys(changed).length) invoke('applyUserProperties', changed);
        },
        pause(value) {
          if (paused === value) return;
          paused = value;
          invoke('setPaused', value);
        }
      };
    })();
    """#
}
