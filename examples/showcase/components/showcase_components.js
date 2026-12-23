// Two React components, written by hand and loaded as they are: no Node, no bundler.
// Dash puts React 18 on the page as `React`, and calls each component with its props plus
// `setProps`, which sends a new value back to your Julia callbacks.
window.showcase_components = (function () {
  const h = React.createElement;

  // [dial-js]
  // Drag up and down, or use the arrow keys. Reports `value` back to Julia.
  function Dial({id, value = 0, min = 0, max = 1, step = 0.01, label, setProps}) {
    const drag = React.useRef(null);
    const angle = -135 + (270 * (value - min)) / (max - min);

    const update = next => {
      const rounded = Math.round(next / step) * step;
      setProps({value: Number(Math.min(max, Math.max(min, rounded)).toFixed(4))});
    };
    const onKeyDown = e => {
      const move = {ArrowUp: 1, ArrowRight: 1, ArrowDown: -1, ArrowLeft: -1}[e.key];
      if (move) { e.preventDefault(); update(value + move * step); }
    };

    return h('div', {
      id, className: 'dial', role: 'slider', tabIndex: 0, onKeyDown,
      'aria-label': label, 'aria-valuemin': min, 'aria-valuemax': max, 'aria-valuenow': value,
      onPointerDown: e => {
        e.currentTarget.setPointerCapture(e.pointerId);
        drag.current = {y: e.clientY, value};
      },
      onPointerMove: e => drag.current &&
        update(drag.current.value + ((drag.current.y - e.clientY) * (max - min)) / 200),
      onPointerUp: () => { drag.current = null; },
      onPointerCancel: () => { drag.current = null; }
    },
      h('svg', {viewBox: '-50 -50 100 100', 'aria-hidden': true},
        h('circle', {r: 46, className: 'dial-rim'}),
        h('circle', {r: 36, className: 'dial-cap'}),
        h('line', {y1: -14, y2: -33, transform: `rotate(${angle})`, className: 'dial-mark'})),
      h('output', null, value.toFixed(2)),
      h('span', null, label));
  }
  // [/dial-js]

  // The simulation on the home page. Julia sends `frame`, one byte per cell, and the component
  // paints it with some light and shade. Drawing on it reports the `strokes` back.
  const STOPS = [[0, 9, 34, 24], [0.3, 22, 84, 44], [0.62, 118, 176, 82], [1, 240, 246, 200]];
  const LUT = Array.from({length: 256}, (_, i) => {
    const t = i / 255, k = Math.max(1, STOPS.findIndex(s => s[0] >= t));
    const [a, b] = [STOPS[k - 1], STOPS[k]], f = (t - a[0]) / (b[0] - a[0]);
    return [1, 2, 3].map(c => a[c] + (b[c] - a[c]) * f);
  });

  function paint(canvas, frame, cols, rows) {
    const bytes = Uint8Array.from(atob(frame), c => c.charCodeAt(0));
    const ctx = canvas.getContext('2d'), image = ctx.createImageData(cols, rows);
    for (let y = 0; y < rows; y++) for (let x = 0; x < cols; x++) {
      const i = y * cols + x, v = bytes[i];
      const dx = v - bytes[y * cols + (x + 1) % cols], dy = v - bytes[((y + 1) % rows) * cols + x];
      const light = 1 + Math.max(-0.45, Math.min(0.55, -(dx + dy) / 90)), rgb = LUT[v];
      for (let c = 0; c < 3; c++) image.data[4 * i + c] = rgb[c] * light;
      image.data[4 * i + 3] = 255;
    }
    ctx.putImageData(image, 0, 0);
  }

  function FieldCanvas({id, frame, cols, rows, label, setProps}) {
    const ref = React.useRef(null), strokes = React.useRef([]), last = React.useRef(0), down = React.useRef(false);

    React.useEffect(() => { if (frame) paint(ref.current, frame, cols, rows); }, [frame]);
    React.useEffect(() => { // let the server rest while nobody can see the picture
      setProps({ready: true});
      let onScreen = true;
      const tell = () => setProps({awake: onScreen && !document.hidden});
      const seen = new IntersectionObserver(([e]) => { onScreen = e.isIntersecting; tell(); });
      seen.observe(ref.current);
      document.addEventListener('visibilitychange', tell);
      return () => { seen.disconnect(); document.removeEventListener('visibilitychange', tell); };
    }, []);

    const draw = e => {
      if (!down.current) return;
      const box = ref.current.getBoundingClientRect(), scale = Math.max(box.width / cols, box.height / rows);
      const x = (e.clientX - box.left - (box.width - cols * scale) / 2) / scale;
      const y = (e.clientY - box.top - (box.height - rows * scale) / 2) / scale;
      last.current += 1;
      strokes.current = [...strokes.current, [last.current, Math.floor(x), Math.floor(y)]].slice(-60);
      setProps({strokes: strokes.current});
    };
    return h('canvas', {
      id, ref, width: cols, height: rows, className: 'field-canvas', role: 'img', 'aria-label': label,
      onPointerDown: e => { down.current = true; e.currentTarget.setPointerCapture(e.pointerId); draw(e); },
      onPointerMove: draw,
      onPointerUp: () => { down.current = false; },
      onPointerCancel: () => { down.current = false; }
    });
  }

  return {Dial, FieldCanvas};
})();
