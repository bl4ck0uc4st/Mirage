/// Cyber Deck's status normally says LIVE once *any* feed has loaded. Label
/// each displayed quote instead, using the project's own responses and dates.
/// Install in the local project's page world after its scripts have loaded.
enum CyberDeckFinance {
    static let script = #"""
    (() => {
      const tabs = document.getElementById('stRanges');
      const rows = document.getElementById('rows');
      const status = document.getElementById('stStat');
      if (!tabs || !rows || !status || tabs.dataset.mirageDates ||
          typeof F2 !== 'object' || typeof STK !== 'object' ||
          typeof F2PAGES === 'undefined' || !Array.isArray(F2PAGES) ||
          typeof fxHome !== 'function' || typeof flapReset !== 'function') return;
      tabs.dataset.mirageDates = '1';

      // The project retains only the price. Keep the matching provider time
      // too, without another request or any access to system networking.
      const quotes = new Map();
      if (typeof window.getData === 'function') {
        const load = window.getData;
        window.getData = async function(url, ...args) {
          const data = await load.call(this, url, ...args);
          const match = /^https:\/\/api\.gold-api\.com\/price\/(BTC|ETH|XAU|XAG|XPT|XPD)\/([A-Z]{3})$/.exec(url);
          if (match && data?.symbol === match[1] && data.currency === match[2]) {
            quotes.set(data.symbol, {home:data.currency, price:Number(data.price), at:Date.parse(data.updatedAt)});
          }
          return data;
        };
      }

      const date = ms => Number.isFinite(ms) && Math.abs(ms) <= 8.64e15 ? new Date(ms).toISOString().slice(0,10) : '';
      const interval = typeof LIVE_MS === 'number' && LIVE_MS > 0 ? LIVE_MS : 300000;
      function spot(symbol, home) {
        const source = F2.live;
        if (source?.home !== home || !(source.p?.[symbol] > 0)) return '';
        const quote = quotes.get(symbol);
        // A project restored mid-session can have only the request time.
        const known = quote?.home === home && quote.price === source.p[symbol] && Number.isFinite(quote.at);
        const at = known ? quote.at : source.at;
        if (!date(at)) return 'CACHED';
        const now = Date.now();
        if (date(at) !== date(now)) return (known ? 'AS OF ' : 'CHECKED ') + date(at);
        const label = now - at > interval ? 'CACHED ' : known ? '' : 'CHECKED ';
        return label + new Date(at).toISOString().slice(11,16) + ' UTC';
      }

      function waitingForStock(page, key) {
        // Yahoo requests run in sequence and can prefetch the following
        // tab. A different index loading does not revive a failed quote.
        if (page === 'movers') return Object.keys(STK.busy).some(k => k.startsWith('mv:') && STK.busy[k]);
        return STK.busy[key] ?? Object.values(STK.busy).some(Boolean);
      }

      function refresh() {
        const index = Number(tabs.querySelector('[data-p].on')?.dataset.p ?? 0);
        const page = F2PAGES[index]?.id;
        const markets = page === 'crypto' || page === 'metals';
        const stocks = ['indexes','stocks','movers'].includes(page);
        if (!markets && !stocks && page !== 'fx') return;
        const home = fxHome();
        let priced = 0, missing = 0, waiting = 0, spots = 0;
        for (const row of rows.children) {
          const field = row.querySelector('.p'), note = row.querySelector('.mo');
          if (!field || !note || !row.dataset.k) continue;
          const key = row.dataset.k.split('|')[0];
          // Cyber Deck stores the full price here while the digits animate.
          if (!/\d/.test(field.dataset.t || '')) {
            const pending = stocks ? waitingForStock(page, key) :
              markets ? F2.busy.mx || F2.busy.live || (!F2.mx && !F2.fail.mx) :
              F2.busy.fx;
            if (pending) { waiting++; continue; }
            missing++;
            flapReset(field, 'UNAVAILABLE');
            continue;
          }
          priced++;
          let caption = '';
          if (markets) {
            caption = spot(key.toUpperCase(), home);
            if (caption) spots++;
            else {
              const day = key === 'hg' ? F2.cu?.at(-1)?.[0] :
                date(F2.mx?.series?.[key]?.at(-1)?.[0]);
              caption = day ? 'DAILY ' + day : 'DAILY';
            }
          } else if (page === 'fx') {
            const day = date(F2.fx?.series?.[key.split('/')[1]]?.at(-1)?.[0]);
            caption = day || F2.fx?.last || 'DAILY';
          } else if (page !== 'movers') {
            caption = date(STK.chart[key]?.series?.at(-1)?.[0]);
          }
          if (caption) {
            note.style.letterSpacing = '.03em';
            note.style.opacity = '.8';
            note.textContent = caption;
          }
        }
        const cadence = Math.round(interval / 60000) + ' MIN+';
        const market = spots ? (spots === priced ? cadence : cadence + ' / DAILY') : 'DAILY';
        const label = missing ? (priced ? 'PARTIAL' : 'UNAVAILABLE') :
          waiting || !priced ? 'LOADING' : markets ? home + ' · ' + market : stocks ? 'DAILY CLOSE' : 'DAILY';
        status.textContent = label + ' ' + (index + 1) + '/' + F2PAGES.length;
        status.classList.toggle('bad', missing > 0);
      }
      // Each completed finance render rebuilds the tab list. Watch just that
      // node so animation frames and our own label writes never trigger work.
      new MutationObserver(refresh).observe(tabs, {childList:true});
      refresh();
    })();
    """#
}
