using Dash

app = dash()

app.layout = html_div() do
    dcc_input(id="input"),
    html_div(id=(type = "out", index = 1)),
    html_div(id=(type = "out", index = 2))
end

callback!(
    """
    function (value, ids) {
        return ids.map(id => 'Client ' + id.index + ' says "' + value + '"');
    }
    """,
    app,
    Output((type = "out", index = ALL), "children"),
    Input("input", "value"),
    State((type = "out", index = ALL), "id")
)

run_server(app)
