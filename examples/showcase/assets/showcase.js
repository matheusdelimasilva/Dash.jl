// Browser-side helpers for the demos.
(function () {
  // Measure what a callback sends, receives and how long it takes, for the callbacks listed here.
  // The result goes into a dcc_store with `set_props`, so ordinary callbacks can use it.
  const watched = {
    'big-chart.figure': 'new-cost', // the first callback for an output has a plain name
    'big-chart.figure@': 'old-cost', // later ones (allow_duplicate) add @ and a hash
    'beat-echo.children': 'beat-time'
  };
  const fetchNow = window.fetch;
  window.fetch = async function (url, options) {
    const body = options && options.body;
    if (!String(url).includes('_dash-update-component') || typeof body !== 'string') return fetchNow.apply(this, arguments);
    const store = watched[JSON.parse(body).output?.replace(/@.*/, '@')];
    if (!store) return fetchNow.apply(this, arguments);
    const start = performance.now(), response = await fetchNow.apply(this, arguments);
    response.clone().text().then(text => window.dash_clientside.set_props(store, {
      data: {up: body.length, down: text.length, ms: performance.now() - start, at: Date.now()}
    }));
    return response;
  };

  const size = n => n < 10000 ? `${n.toLocaleString('en')} bytes` : `${(n / 1e6).toFixed(2)} MB`;
  const el = (type, children, className) => ({namespace: 'dash_html_components', type, props: {children, className}});
  const pretty = text => { try { return JSON.stringify(JSON.parse(text), null, 2); } catch { return text; } };
  const post = (path, data) => fetchNow(path, {
    method: 'POST', body: JSON.stringify(data),
    headers: {'Content-Type': 'application/json', Accept: 'application/json, text/event-stream'}
  }).then(r => r.text());

  window.dash_clientside = Object.assign({}, window.dash_clientside, {showcase: {
    cost: (c, style) => {
      const total = c.up + c.down, share = Math.max(0.4, Math.min(100, total / 14200));
      return [{...style, width: `${share}%`}, `${size(total)} moved (${size(c.up)} up, ${size(c.down)} down) in ${Math.max(1, Math.round(c.ms))} ms`];
    },

    openAll: (on, ids) => ids.map(() => on.includes('on')),

    nav: (path, ids) => ids.map(({path: p}) => p === path || (p !== '/' && path && path.startsWith(p + '/')) ? 'here' : ''),

    // Read a page the way a chat tool does: fetch its HTML and look at the tags.
    preview: async path => {
      const doc = new DOMParser().parseFromString(await fetchNow(path).then(r => r.text()), 'text/html');
      const tag = name => doc.querySelector(`meta[property="og:${name}"], meta[name="${name}"]`)?.content || '';
      return [el('Span', location.host + path), el('Strong', tag('title') || doc.title), el('P', tag('description'))];
    },

    askAll: async (n, load, span) => {
      const body = {load, span};
      const call = {jsonrpc: '2.0', id: 1, method: 'tools/call', params: {name: 'beam_deflection', arguments: body}};
      const requests = [`POST /api/deflection\n${JSON.stringify(body)}`, `POST /_mcp\nCall the tool “beam_deflection” with\n${JSON.stringify(body)}`];
      if (!n) return [...requests, 'Not asked yet', 'Not asked yet'];
      const [script, ai] = await Promise.all([post('/api/deflection', body), post('/_mcp', call)]);
      const result = JSON.parse(ai);
      return [...requests, pretty(script), result.error ? result.error.message : result.result.content.map(c => c.text).join('\n')];
    },

    askRoute: async () => {
      const path = window.dash_clientside.callback_context.triggered_id === 'ask-health' ? '/health' : '/status';
      return `GET ${path}\n\n${pretty(await fetchNow(path).then(r => r.text()))}`;
    }
  }});
})();
