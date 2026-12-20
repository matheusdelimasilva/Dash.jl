// Clientside callback functions referenced from Julia with ClientsideFunction(namespace, name).
// Dash loads every .js file in assets/ automatically.
window.dash_clientside = Object.assign({}, window.dash_clientside, {
    figures: {
        // Input: new title; State: current figure. Returns a modified copy of the figure.
        set_title: function (title, figure) {
            if (!figure) { return window.dash_clientside.no_update; }
            const fig = JSON.parse(JSON.stringify(figure));
            fig.layout = fig.layout || {};
            fig.layout.title = { text: title || '(empty title)' };
            return fig;
        }
    },
    callbacks: {
        // Multi-output clientside callback: returns an array, one entry per Output.
        reverse_and_length: function (value) {
            const s = value || '';
            return [s.split('').reverse().join(''), String(s.length)];
        }
    }
});
