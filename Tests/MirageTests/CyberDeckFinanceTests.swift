import JavaScriptCore
import Testing
@testable import Mirage

struct CyberDeckFinanceTests {
    @Test func labelsReflectDisplayedDataEvenWhenAnotherFeedIsHealthy() throws {
        // No network or live Workshop project needed. Simulate one completed
        // tab update at a time, including a quote whose rolling digits differ
        // from the actual price in data-t.
        let js = try #require(JSContext())
        js.evaluateScript(#"""
        const window = globalThis;
        const F2PAGES = ['fx','crypto','indexes','stocks','movers'].map(id => ({id}));
        const FX = Date.parse('2026-12-17T12:00Z'), DAY = Date.parse('2026-12-18T12:00Z');
        Date.now = () => Date.parse('2026-12-19T10:01Z');
        let home = 'EUR', requests = 0;
        const fxHome = () => home;
        const F2 = {busy:{},fail:{},fx:{series:{USD:[[FX,1.2]]}},
                    mx:{series:{xrp:[[DAY,1]],eth:[[DAY,2]]}}};
        const STK = {busy:{}, chart:{}};
        async function getData() {
          requests++;
          return {symbol:'BTC',currency:'EUR',price:3,updatedAt:'2026-12-19T10:00Z'};
        }
        let refresh, page;
        const tabs = {dataset:{},querySelector:()=>({dataset:{p:page}})};
        const status = {classList:{toggle(){}}}, rows = {children:[]};
        const document = {getElementById:id=>({stRanges:tabs,stStat:status,rows})[id]};
        class MutationObserver { constructor(fn){ refresh = fn; } observe(){} }
        function flapReset(field,value) { delete field.dataset.t; field.textContent = value; }
        function render(index, symbols) {
          page = index;
          rows.children = Object.entries(symbols).map(([k,t]) => {
            const field = {dataset:{t}}, note = {style:{}};
            return {dataset:{k},field,note,querySelector:s=>s==='.p' ? field : note};
          });
          status.textContent = 'LIVE';
          refresh();
          return [status.textContent,...rows.children.map(r=>r.note.textContent || r.field.textContent)].join('|');
        }
        """#)
        js.evaluateScript(CyberDeckFinance.script)
        js.evaluateScript(CyberDeckFinance.script)
        js.evaluateScript(#"""
        getData('https://api.gold-api.com/price/BTC/EUR').then(j=>{
          F2.live = {home,at:Date.now(),p:{BTC:j.price}};
        })
        """#)
        func render(_ expression: String) -> String? { js.evaluateScript(expression)?.toString() }
        #expect(render("render(1,{btc:'€3',eth:'€2',xrp:'€1'})") ==
                "EUR · 5 MIN+ / DAILY 2/5|10:00 UTC|DAILY 2026-12-18|DAILY 2026-12-18")
        #expect(render("render(0,{'EUR/USD':'1.2'})") == "DAILY 1/5|2026-12-17")
        #expect(render("home='USD';render(1,{eth:'$2'})") == "USD · DAILY 2/5|DAILY 2026-12-18")
        #expect(render("STK.busy.IX=true;render(2,{IX:'LOADING'})") == "LOADING 3/5|")
        #expect(render("STK.busy.IX=false;render(2,{IX:'LOADING'})") == "UNAVAILABLE 3/5|UNAVAILABLE")
        #expect(render("render(4,{mv:'LOADING'})") == "UNAVAILABLE 5/5|UNAVAILABLE")
        #expect(js.evaluateScript("requests")?.toInt32() == 1)
        #expect(js.exception == nil)
    }
}
