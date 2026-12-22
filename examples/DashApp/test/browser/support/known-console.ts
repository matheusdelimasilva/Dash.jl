/**
 * Console errors a clean run logs with Dash 4.5.2 (React 18.3) and
 * DashBootstrapComponents 1.4.1, whose bundle was built for React 16. Each one is a React
 * development-mode warning or a MathJax message matched by its own wording and by where
 * it comes from, so it cannot hide a different error. Everything else that reaches
 * `console.error`, every uncaught page error and every failed app request fails the
 * test that caused it. Console warnings are recorded in the test attachments only.
 */
export interface KnownConsoleError {
  name: string;
  /** Matched against the full console text, component stack included. */
  pattern: RegExp;
  /** Matched against the script that logged it, when the text has no stack. */
  url?: RegExp;
  reason: string;
}

export const KNOWN_CONSOLE_ERRORS: KnownConsoleError[] = [
  {
    name: 'react-default-props',
    // The first stack frame is the component that still uses defaultProps.
    pattern:
      /^Warning: %s: Support for defaultProps will be removed from function components in a future major release\.[^\n]*\n\s+at [^\n]*\/_dash-component-suites\/(dash_bootstrap_components|dash\/dcc)\//,
    reason: 'React 18.3 deprecation notice for the component libraries Dash.jl serves unchanged.',
  },
  {
    name: 'react-unknown-prop-dbc',
    pattern:
      /^Warning: React does not recognize the `%s` prop on a DOM element\.[^\n]*%s (setProps setprops|componentPath componentpath|_passedComponent _passedcomponent|_newRender _newrender)\s*\n(\s+at (nav|div)\n)\s+at [^\n]*\/dash_bootstrap_components\//,
    reason: "DashBootstrapComponents 1.4.1 forwards Dash's own props to the <nav> or <div> element it renders.",
  },
  {
    name: 'react-key-read-as-prop-dbc',
    pattern: /^Warning: %s: `key` is not a prop\.[^\n]*%s DashWrapper\s*\n\s+at [^\n]*\/dash_bootstrap_components\//,
    reason: 'DashBootstrapComponents 1.4.1 (tabs, accordion) reads the `key` of its children.',
  },
  {
    name: 'mathjax-detached-formula',
    pattern: /^Error: <svg> attribute (width|height|viewBox): Expected (length|number), "[^"]*NaN[^"]*"\.$/,
    url: /\/dash\/dcc\/async-mathjax\.js/,
    reason: 'MathJax measures a formula whose page was left before it finished typesetting (timing dependent).',
  },
];
