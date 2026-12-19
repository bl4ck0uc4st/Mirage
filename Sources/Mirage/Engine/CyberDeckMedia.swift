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
        if (typeof callback !== 'function') return;
        events.set('Audio', callback);
        // Cyber Deck expects a continuous Windows audio stream and otherwise
        // reports an error after 15 seconds. Mirage sends levels only during
        // opted-in playback and reports real capture failures in the inspector.
        if (typeof audioWarned === 'boolean') audioWarned = true;
      };
      const send = (kind, data) => {
        try { events.get(kind)?.(data); } catch (_) {}
      };
      function publishTrack(song) {
        // setTrack also writes names to the scrolling log. Keep a source-only
        // entry there so a paused song doesn't linger in a screen share.
        const log = window.log;
        const detail = 'MEDIA ' + song.title + (song.artist ? ' - ' + song.artist : '');
        try {
          if (typeof log === 'function') {
            window.log = (message, ...args) =>
              log.call(window, message === detail ? 'MEDIA ' + song.source : message, ...args);
          }
          send('Properties', {title:song.title, artist:song.artist, albumTitle:song.albumTitle});
        } finally {
          if (typeof log === 'function') window.log = log;
        }
      }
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
            publishTrack(song);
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
