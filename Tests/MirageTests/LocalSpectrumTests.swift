import AppKit
import Testing
import WebKit
@testable import Mirage

struct LocalSpectrumTests {
    private let files = FileManager.default

    private func fixture() throws -> (URL, URL, URL) {
        let folder = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let pages = folder.appendingPathComponent("web assets")
        try files.createDirectory(at: pages, withIntermediateDirectories: true)
        let page = pages.appendingPathComponent("index.html")
        try Data().write(to: page)
        let manifest = #"{"type":"web","file":"web assets/index.html"}"#
        try Data(manifest.utf8).write(to: folder.appendingPathComponent("project.json"))
        return (folder, page, pages.appendingPathComponent("spectrum.bin"))
    }

    @Test func onlyAcceptsBoundedDataBesideTheDeclaredEntry() async throws {
        let (folder, page, file) = try fixture()
        defer { try? files.removeItem(at: folder) }
        try Data([7]).write(to: folder.appendingPathComponent("spectrum.bin"))
        #expect(await LocalSpectrum.script(page: page, root: folder) == nil)
        try files.createSymbolicLink(at: file, withDestinationURL: folder.appendingPathComponent("spectrum.bin"))
        #expect(await LocalSpectrum.script(page: page, root: folder) == nil)
        try files.removeItem(at: file)
        try Data(count: LocalSpectrum.byteLimit + 1).write(to: file)
        #expect(await LocalSpectrum.script(page: page, root: folder) == nil)
        try Data([0, 255]).write(to: file)
        #expect(await LocalSpectrum.script(page: file, root: folder) == nil)
        #expect(await LocalSpectrum.script(page: page, root: folder) != nil)
    }

    @MainActor @Test func webKitLoadsSpectrumAndPreservesUnrelatedDrawing() async throws {
        _ = NSApplication.shared
        let (folder, page, file) = try fixture()
        defer { try? files.removeItem(at: folder) }
        try Data([0, 127, 255]).write(to: file)
        let html = #"""
        <!DOCTYPE html><canvas id="spectrum" width="200" height="160"></canvas><script>
        const other = document.createElement('canvas').getContext('2d');
        const ctx = document.querySelector('canvas').getContext('2d');
        const gradient = ctx.createLinearGradient(0,0,100,0);
        gradient.addColorStop(0,'#00ffff'); gradient.addColorStop(1,'#ffcc00');
        ctx.scale(2,2); ctx.lineCap='round'; ctx.lineWidth=2; ctx.strokeStyle=gradient;
        ctx.shadowColor='#00ffff'; ctx.shadowBlur=8;
        const shadow = ctx.shadowColor;
        let copies = 0;
        const draw = ctx.drawImage;
        ctx.drawImage = function(...args) { copies++; return draw.apply(this,args); };
        function line(end) {
          ctx.beginPath(); ctx.moveTo(50,60); ctx.lineTo(end,20); ctx.stroke();
        }
        line(50);
        const rgba = ctx.getImageData(0,0,200,160).data;
        const alpha = x => rgba[(80*200+x)*4+3];
        const good = copies > 0 && alpha(100)>220 && alpha(105)>0 &&
                     ctx.shadowColor===shadow && ctx.strokeStyle===gradient;
        const first=copies;
        line(60);
        ctx.setLineDash([2,5]); line(50);
        ctx.setLineDash([]); ctx.beginPath(); ctx.moveTo(50,60); ctx.lineTo(50,20);
        ctx.lineTo(60,10); ctx.stroke();
        gradient.addColorStop(0.5,'transparent'); line(50);
        const safe = copies===first && other.stroke===CanvasRenderingContext2D.prototype.stroke;
        Promise.all(['spectrum.bin','./spectrum.bin','data:text/plain,other'].map(async url => {
          const r = await fetch(url);
          return Array.from(new Uint8Array(await r.arrayBuffer())).join(',');
        })).then(data => {window.result=[good,safe,...data].join('|')})
           .catch(error => {window.result=String(error)});
        </script>
        """#
        try Data(html.utf8).write(to: page)
        let view = WebRendererView(mode: .page(page: page, readAccess: folder),
                                   options: PlaybackOptions(scaling: .fit, speed: 1, volume: 0))
        defer { view.tearDown() }
        view.setPlaying(true)
        var result: String?
        for _ in 0..<100 {
            result = try? await view.webView.evaluateJavaScript("window.result") as? String
            if result != nil { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(result == "true|true|0,127,255|0,127,255|111,116,104,101,114")
    }
}
