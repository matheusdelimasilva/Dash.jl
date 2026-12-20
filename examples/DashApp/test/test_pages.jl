# Page-specific callbacks: plots, figure formats, core components, table, bootstrap, html.

"A figure response must have a non-empty data array (or be an empty/null figure)."
has_traces(fig) = fig isa AbstractDict && haskey(fig, :data) && !isempty(fig[:data])

@testset "pages" begin
    @testset "plots/basic" begin
        for (out, input, value, trace_type) in [
                ("pb-scatter.figure", "pb-scatter-mode.value", "lines", "scatter"),
                ("pb-bar.figure", "pb-barmode.value", "stack", "bar"),
                ("pb-hist.figure", "pb-histnorm.value", "percent", "histogram"),
                ("pb-template-graph.figure", "pb-template.value", "plotly_dark", "scatter")]
            s, r = callback(out; inputs = Dict(input => value))
            fig = resp(r, split(out, ".")[1], "figure")
            @test s == 200
            @test has_traces(fig)
            @test fig[:data][1][:type] == trace_type
        end
        _, r = callback("pb-bar.figure"; inputs = Dict("pb-barmode.value" => "stack"))
        @test resp(r, "pb-bar", "figure")[:layout][:barmode] == "stack"
        _, r = callback("pb-template-graph.figure"; inputs = Dict("pb-template.value" => "plotly_dark"))
        @test haskey(resp(r, "pb-template-graph", "figure")[:layout], :template)
    end

    @testset "plots/scientific" begin
        out = "..ps-heatmap.figure...ps-contour.figure...ps-surface.figure.."
        s, r = callback(out; inputs = Dict("ps-colorscale.value" => "Jet", "ps-freq.value" => 2),
                        changed = ["ps-colorscale.value"])
        @test resp(r, "ps-heatmap", "figure")[:data][1][:colorscale] == "Jet"
        @test resp(r, "ps-surface", "figure")[:data][1][:type] == "surface"
        s, r = callback(out; inputs = Dict("ps-colorscale.value" => "Jet", "ps-freq.value" => 2),
                        changed = ["ps-freq.value"])
        @test !haskey(r, Symbol("ps-heatmap")) && !haskey(r, Symbol("ps-contour"))
        @test haskey(r, Symbol("ps-surface"))
        for tab in ["treemap", "sunburst", "icicle"]
            _, r = callback("ps-hierarchy.figure"; inputs = Dict("ps-hierarchy-tabs.active_tab" => tab))
            @test resp(r, "ps-hierarchy", "figure")[:data][1][:type] == tab
        end
        for kind in ["candlestick", "ohlc"]
            _, r = callback("ps-finance.figure"; inputs = Dict("ps-finance-kind.value" => kind))
            @test resp(r, "ps-finance", "figure")[:data][1][:type] == kind
        end
        _, r = callback("ps-indicator.figure"; inputs = Dict("ps-gauge.value" => 33))
        @test resp(r, "ps-indicator", "figure")[:data][1][:value] == 33
    end

    @testset "plots/maps" begin
        _, r = callback("pm-scattergeo.figure"; inputs = Dict("pm-projection.value" => "orthographic"))
        @test resp(r, "pm-scattergeo", "figure")[:layout][:geo][:projection][:type] == "orthographic"
        _, r = callback("pm-choropleth.figure"; inputs = Dict("pm-year.value" => 1952, "pm-metric.value" => "pop"))
        fig = resp(r, "pm-choropleth", "figure")
        @test fig[:data][1][:type] == "choropleth"
        @test length(fig[:data][1][:locations]) == 20
    end

    @testset "plots/interactive" begin
        out = "..pi-click-out.children...pi-hover-out.children...pi-selected-out.children...pi-relayout-out.children.."
        selected = Dict("points" => [Dict("customdata" => 1), Dict("customdata" => 51)], "range" => Dict("x" => [1, 2]))
        s, r = callback(out; inputs = Dict("pi-crossfilter.selectedData" => selected,
                                           "pi-crossfilter.relayoutData" => Dict("xaxis.range[0]" => 2)))
        @test JSON3.read(resp(r, "pi-selected-out", "children"))[:points] == 2
        @test resp(r, "pi-click-out", "children") == "null"
        _, r = callback("pi-selection-hist.figure"; inputs = Dict("pi-crossfilter.selectedData" => selected))
        @test length(resp(r, "pi-selection-hist", "figure")[:data][1][:x]) == 2

        hover = Dict("points" => [Dict("text" => "Norway", "x" => 1, "y" => 2)])
        _, r = callback("pi-hover-detail.figure"; inputs = Dict("pi-hover-source.hoverData" => hover))
        @test resp(r, "pi-hover-detail", "figure")[:data][1][:name] == "Norway"
        s, _ = callback("pi-hover-detail.figure"; inputs = Dict("pi-hover-source.hoverData" => nothing))
        @test s == 204

        _, r = callback("pi-live.extendData"; inputs = Dict("pi-live-interval.n_intervals" => 5))
        ext = resp(r, "pi-live", "extendData")
        @test length(ext) == 3 && ext[1][:x] == [[5]] && ext[2] == [0] && ext[3] == 200

        out = "..pi-live-interval.disabled...pi-live-state.children.."
        _, r = callback(out; inputs = Dict("pi-live-start.n_clicks" => 1, "pi-live-stop.n_clicks" => 0))
        @test resp(r, "pi-live-interval", "disabled") == false
        _, r = callback(out; inputs = Dict("pi-live-start.n_clicks" => 1, "pi-live-stop.n_clicks" => 1),
                        changed = ["pi-live-stop.n_clicks"])
        @test resp(r, "pi-live-interval", "disabled") == true

        _, r = callback("pi-config-graph.config"; inputs = Dict("pi-config-options.value" => ["scrollZoom"]))
        config = resp(r, "pi-config-graph", "config")
        @test config[:scrollZoom] == true && config[:displayModeBar] == false
        @test config[:toImageButtonOptions][:format] == "svg"

        _, r = callback("pi-loading.type"; inputs = Dict("pi-loading-type.value" => "cube"))
        @test resp(r, "pi-loading", "type") == "cube"

        layout = as_json(DashApp.plots_interactive_layout(Dict{String,String}()))
        anim = first(n for n in walk_nodes(layout) if get(n[:props], :id, nothing) == "pi-animation")
        @test length(anim[:props][:figure][:frames]) == 12
        sub = first(n for n in walk_nodes(layout) if get(n[:props], :id, nothing) == "pi-subplots")
        @test length(sub[:props][:figure][:data]) == 5
        @test haskey(sub[:props][:figure][:layout], :polar)
    end

    @testset "plots/formats: $label" for (key, label, _) in DashApp.FIGURE_FORMATS
        out = "..ff-dynamic.figure...ff-format-info.children.."
        s, r = callback(out; inputs = Dict("ff-format.value" => key))
        @test s == 200
        fig = r[Symbol("ff-dynamic")][:figure]
        if key == "empty"
            @test isempty(fig[:data])
        else
            @test has_traces(fig)
            @test !haskey(fig, :_conversion_error)
            # PlotlyBase's `config` must not leak into the figure (DashBase strips it).
            @test !haskey(fig, :config)
        end
    end

    @testset "core components" begin
        out = "cc-dropdown-output.children"
        _, r = callback(out; inputs = Dict("cc-dropdown-single.value" => "NYC", "cc-dropdown-multi.value" => ["a"]))
        @test JSON3.read(resp(r, "cc-dropdown-output", "children"))[:single] == "NYC"

        _, r = callback("cc-date-output.children"; inputs = Dict("cc-date-single.date" => "2024-06-15",
            "cc-date-range.start_date" => "2024-06-01", "cc-date-range.end_date" => "2024-06-11T00:00:00"))
        @test JSON3.read(resp(r, "cc-date-output", "children"))[:nights] == 10

        types = DashApp.CC_INPUT_TYPES
        _, r = callback("cc-input-output.children";
                        inputs = Dict("cc-input-number.value" => 2.5, "cc-input-text.value" => "t"),
                        state = Dict("cc-input-text.n_submit" => 3))
        parsed = JSON3.read(resp(r, "cc-input-output", "children"))
        @test parsed[:number] == 2.5 && parsed[Symbol("text.n_submit")] == 3

        text = "hello upload"
        contents = "data:text/plain;base64," * DashApp.Base64.base64encode(text)
        s, r = callback("cc-upload-output.children"; inputs = Dict("cc-upload.contents" => [contents]),
                        state = Dict("cc-upload.filename" => ["a.txt"], "cc-upload.last_modified" => [1.7e12]))
        @test s == 200
        table_text = tree_text(resp(r, "cc-upload-output", "children"))
        @test occursin("a.txt", table_text) && occursin(string(length(text)), table_text)

        dl = "cc-download.data"
        expect = Dict("cc-dl-text" => ("hello.txt", false), "cc-dl-csv" => ("sales.csv", false),
                      "cc-dl-bytes" => ("bytes.bin", true), "cc-dl-file" => ("dashapp-logo.svg", true))
        for (btn, (filename, base64)) in expect
            s, r = callback(dl; inputs = Dict("$btn.n_clicks" => 1), changed = ["$btn.n_clicks"])
            data = resp(r, "cc-download", "data")
            @test data[:filename] == filename
            @test data[:base64] == base64
            @test !isempty(data[:content])
        end
        _, r = callback(dl; inputs = Dict("cc-dl-csv.n_clicks" => 1), changed = ["cc-dl-csv.n_clicks"])
        @test startswith(resp(r, "cc-download", "data")[:content], "id,region,product")

        for tab in ["inputs", "upload", "markdown"]
            _, r = callback("cc-tabs-content.children"; inputs = Dict("cc-tabs.value" => tab))
            @test resp(r, "cc-tabs-content", "children")[:props][:id] == "cc-tab-$tab-content"
        end

        out = "..cc-tooltip.show...cc-tooltip.bbox...cc-tooltip.children.."
        hover = Dict("points" => [Dict("pointNumber" => 3, "bbox" => Dict("x0" => 1, "x1" => 2, "y0" => 3, "y1" => 4))])
        _, r = callback(out; inputs = Dict("cc-tooltip-graph.hoverData" => hover))
        @test resp(r, "cc-tooltip", "show") == true
        @test occursin("Tokyo", tree_text(resp(r, "cc-tooltip", "children")))
        _, r = callback(out; inputs = Dict("cc-tooltip-graph.hoverData" => nothing))
        @test resp(r, "cc-tooltip", "show") == false
        @test !haskey(r[Symbol("cc-tooltip")], :bbox)

        _, r = callback("cc-confirm.displayed"; inputs = Dict("cc-confirm-btn.n_clicks" => 1))
        @test resp(r, "cc-confirm", "displayed") == true
    end

    @testset "datatable" begin
        out = "..dt-backend.data...dt-backend.page_count...dt-backend-info.children.."
        base = Dict("dt-backend.page_current" => 0, "dt-backend.page_size" => 6, "dt-backend.sort_by" => [],
                    "dt-backend.filter_query" => "")
        _, r = callback(out; inputs = base)
        @test length(resp(r, "dt-backend", "data")) == 6
        @test resp(r, "dt-backend", "page_count") == 4

        _, r = callback(out; inputs = merge(base, Dict("dt-backend.page_current" => 3)))
        @test length(resp(r, "dt-backend", "data")) == 2

        _, r = callback(out; inputs = merge(base, Dict("dt-backend.sort_by" => [Dict("column_id" => "units",
                                                                                    "direction" => "desc")])))
        units = [row[:units] for row in resp(r, "dt-backend", "data")]
        @test issorted(units; rev = true)

        _, r = callback(out; inputs = merge(base, Dict("dt-backend.filter_query" => "{region} s= North")))
        @test all(row -> row[:region] == "North", resp(r, "dt-backend", "data"))
        @test resp(r, "dt-backend", "page_count") == 1

        data = as_json(DashApp.dt_records())
        _, r = callback("dt-native.data"; inputs = Dict("dt-add-row.n_clicks" => 1),
                        state = Dict("dt-native.data" => data, "dt-native.columns" => as_json(DashApp.dt_columns())))
        rows = resp(r, "dt-native", "data")
        @test length(rows) == length(data) + 1
        @test rows[end][:id] == 21

        out = "..dt-native-info.children...dt-native-graph.figure.."
        _, r = callback(out; inputs = Dict("dt-native.derived_virtual_data" => data[1:5],
                                           "dt-native.derived_virtual_selected_rows" => [1]))
        @test length(resp(r, "dt-native-graph", "figure")[:data][1][:x]) == 5

        cols = as_json(DashApp.dt_columns())
        money = first(c for c in cols if c[:id] == "price")[:format]
        @test money[:specifier] == "\$,.2f"
    end

    @testset "bootstrap" begin
        out = "..bs-email.valid...bs-email.invalid.."
        _, r = callback(out; inputs = Dict("bs-email.value" => "me@example.com"))
        @test resp(r, "bs-email", "valid") == true && resp(r, "bs-email", "invalid") == false
        _, r = callback(out; inputs = Dict("bs-email.value" => "nope"))
        @test resp(r, "bs-email", "valid") == false && resp(r, "bs-email", "invalid") == true

        out = "..bs-modal.is_open...bs-modal-count.children.."
        _, r = callback(out; inputs = Dict("bs-modal-open.n_clicks" => 2), changed = ["bs-modal-open.n_clicks"])
        @test resp(r, "bs-modal", "is_open") == true && resp(r, "bs-modal-count", "children") == "2"
        _, r = callback(out; inputs = Dict("bs-modal-close.n_clicks" => 1), changed = ["bs-modal-close.n_clicks"])
        @test resp(r, "bs-modal", "is_open") == false && !haskey(r, Symbol("bs-modal-count"))


        _, r = callback("..bs-progress.value...bs-progress.label.."; inputs = Dict("bs-progress-interval.n_intervals" => 10))
        @test resp(r, "bs-progress", "value") == 40 && resp(r, "bs-progress", "label") == "40%"

        _, r = callback("bs-btn-total.children"; inputs = Dict("bs-btn-primary.n_clicks" => 2, "bs-btn-danger.n_clicks" => 3))
        @test resp(r, "bs-btn-total", "children") == "5"

        _, r = callback("bs-dropdown-output.children"; inputs = Dict("bs-dd-item-2.n_clicks" => 1),
                        changed = ["bs-dd-item-2.n_clicks"])
        @test resp(r, "bs-dropdown-output", "children") == "bs-dd-item-2.n_clicks"

        _, r = callback("bs-table-wrapper.children"; inputs = Dict("bs-table-options.value" => ["bordered", "dark"]))
        table = resp(r, "bs-table-wrapper", "children")
        @test table[:props][:bordered] == true && table[:props][:color] == "dark"

        dep = find_dep("bs-form-output.children")
        state = Dict(dep_key(s) => "x" for s in dep[:state])
        _, r = callback("bs-form-output.children"; inputs = Dict("bs-submit.n_clicks" => 1), state = state)
        form = JSON3.read(resp(r, "bs-form-output", "children"))
        @test form[:submit_clicks] == 1 && form[:email] == "x" && form[:textarea] == "x"
    end

    @testset "html" begin
        _, r = callback("ht-clicks-output.children"; inputs = Dict("ht-button.n_clicks" => 1, "ht-span.n_clicks" => 2,
                                                                  "ht-div.n_clicks" => 3))
        @test JSON3.read(resp(r, "ht-clicks-output", "children"))[:div] == 3
        layout = as_json(DashApp.html_components_layout(Dict{String,String}()))
        attrs = first(n for n in walk_nodes(layout) if get(n[:props], :id, nothing) == "ht-data-attrs")[:props]
        @test attrs[Symbol("data-testid")] == "ht-data-attrs"
        @test attrs[Symbol("aria-label")] == "an aria label"
    end
end
