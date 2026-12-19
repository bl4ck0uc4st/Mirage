import Foundation

/// The local project subscribes during page load. Its callbacks can receive data
/// from Mirage, but the page has no way to ask for access or control a player.
enum CyberDeckMedia {
    static let script = #"""
    (() => {
      if (location.protocol !== 'file:') return;
      const events = new Map();
      let old = null, reset;
      for (const kind of ['Properties', 'Thumbnail', 'Timeline', 'Playback', 'Status']) {
        window['wallpaperRegisterMedia' + kind + 'Listener'] = callback => {
          if (typeof callback === 'function') events.set(kind, callback);
        };
      }
      window.wallpaperRegisterAudioListener = callback => {
        if (typeof callback === 'function') events.set('Audio', callback);
      };
      const send = (kind, data) => {
        try { events.get(kind)?.(data); } catch (_) {}
      };
      // If only metadata is enabled, hide the project's "no signal" placeholder.
      function showBars(visible) {
        const canvas = document.getElementById('viz');
        if (canvas) canvas.style.visibility = visible ? '' : 'hidden';
      }
      window.__mirageDeck = {
        update(song) {
          if (typeof CONFIG === 'undefined' || !CONFIG || !events.has('Properties')) return;
          CONFIG.lyrics = 'off';
          if (CONFIG.lyrics !== 'off') return;
          if (!song) {
            send('Playback', {state:0});
            send('Status', {enabled:false});
            send('Thumbnail', {thumbnail:''});
            old = null;
            clearTimeout(reset);
            showBars(false);
            return;
          }
          if (!old || old.source !== song.source || old.title !== song.title ||
              old.artist !== song.artist || old.albumTitle !== song.albumTitle) {
            send('Status', {enabled:true});
            send('Properties', {title:song.title, artist:song.artist, albumTitle:song.albumTitle});
            showBars(false);
          }
          if (!old || old.thumbnail !== song.thumbnail) send('Thumbnail', {thumbnail:song.thumbnail});
          send('Playback', {state:1});
          send('Timeline', {position:song.position, duration:song.duration});
          old = song;
        },
        levels(values) {
          if (!old || old.source !== 'Spotify' || values.length !== 128) return;
          send('Audio', values);
          showBars(true);
          clearTimeout(reset);
          reset = setTimeout(() => showBars(false), 1300);
        }
      };
    })();
    """#
}
