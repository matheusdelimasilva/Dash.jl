// A hand-written component package for tests. No build step: React comes from the page.
(function () {
    var h = React.createElement;

    // A prop holding an unconverted component would make React throw here, as in a real package.
    function text(value) {
        return value === undefined || value === null ? '(none)' : value;
    }

    function Panel(props) {
        function list(name, render) {
            var value = props[name];
            if (!value) return null;
            var keys = Array.isArray(value) ? value.map(function (_, i) { return i; }) : Object.keys(value).sort();
            return h('ul', {id: props.id + '-' + name}, keys.map(function (k) {
                return h('li', {key: k}, render(value[k]));
            }));
        }
        return h('section', {id: props.id},
            h('span', {id: props.id + '-icon'}, text(props.icon)),
            h('span', {id: props.id + '-loader'}, text(props.loader && props.loader.label)),
            list('items', function (item) { return text(item.label); }),
            list('options', function (item) { return text(typeof item === 'object' ? item.label : item); }),
            list('slots', text),
            props.children);
    }

    // Has no `id` prop.
    function Group(props) {
        return h('div', null, props.children);
    }

    window.nested_props_fixture = {Panel: Panel, Group: Group};
})();
