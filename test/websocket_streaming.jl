# Standalone: julia -t 2 --project=. vendor/DashNext.jl/test/websocket_streaming.jl (from DashApp)
using Test
using Dash
import Dash: HTTP, JSON3, CodecZlib, Sockets

function _free_port()
    probe = Sockets.listen(Sockets.localhost, 0)
    port = Int(Sockets.getsockname(probe)[2])
    close(probe)
    return port
end

function _with_live_server(f, app; path_prefix::String = "")
    port = _free_port()
    base_url = "http://127.0.0.1:$(port)"
    ws_base_url = "ws://127.0.0.1:$(port)"
    server_task = @async run_server(app, "127.0.0.1", port)

    ready = false
    probe_url = "$(base_url)$(path_prefix)/_dash-dependencies"
    for _ in 1:200
        try
            r = HTTP.get(probe_url; retry = false, readtimeout = 2)
            if r.status == 200
                ready = true
                break
            end
        catch
        end
        sleep(0.05)
    end
    ready || error("Live server on port $(port) failed to start in time")

    try
        return f(base_url, ws_base_url, port)
    finally
        try
            schedule(server_task, InterruptException(); error = true)
            wait(server_task)
        catch
        end
    end
end

# Status of a WebSocket handshake the server refuses with `Connection: close`. `HTTP.get`
# skips the body of such a response when it arrives before its own writer task has finished,
# and then throws an EOFError. `HTTP.open` writes and reads in order.
function _ws_handshake_status(base_url, headers::Pair...)
    r = HTTP.open("GET", "$(base_url)/_dash-ws-callback", [
        "Upgrade" => "websocket",
        "Connection" => "Upgrade",
        "Sec-WebSocket-Key" => "dGhlIHNhbXBsZSBub25jZQ==",
        "Sec-WebSocket-Version" => "13",
        headers...,
    ]; retry = false, status_exception = false) do io
        HTTP.startread(io)
        read(io)
    end
    return r.status
end

# Open a WebSocket on a fresh TCP connection. Without `forcenew`, HTTP.jl can reuse an idle
# pooled socket from `_with_live_server`'s readiness probe while its `monitor_idle_connection`
# task is still attached; on close, that task can close the socket concurrently with
# `closewrite` -> `flush` -> `Sockets.nagle` and fail with `IOError: stream is closed or unusable`.
_open_ws(f, url; kw...) = HTTP.WebSockets.open(f, url; forcenew = true, kw...)

function _extract_dash_config(html::AbstractString)
    m = match(r"<script id=\"_dash-config\" type=\"application/json\">(.*?)</script>"s, html)
    @assert !isnothing(m) "Missing _dash-config script tag"
    return JSON3.read(m.captures[1])
end

function _gzip_bytes(data::AbstractVector{UInt8})
    return transcode(CodecZlib.GzipCompressor, Vector{UInt8}(data))
end

function _gzip_json(obj)
    return _gzip_bytes(Vector{UInt8}(JSON3.write(obj)))
end

function _stream_post_ndjson(url::String, payload; headers = Pair{String, String}[], on_line = nothing)
    body_bytes = Vector{UInt8}(JSON3.write(payload))
    req_headers = vcat(["Content-Type" => "application/json"], headers)
    status = Ref(0)
    resp_headers = Ref{Vector{Pair{String, String}}}(Pair{String, String}[])
    lines = String[]
    raw_lines = String[]
    times = Float64[]
    t0 = time()

    try
        HTTP.open("POST", url, req_headers; retry = false) do io
            write(io, body_bytes)
            HTTP.closewrite(io)
            HTTP.startread(io)
            status[] = io.message.status
            resp_headers[] = [String(k) => String(v) for (k, v) in io.message.headers]
            buf = ""
            while !eof(io)
                chunk = String(readavailable(io))
                isempty(chunk) && continue
                buf *= chunk
                while (nl = findfirst(==('\n'), buf)) !== nothing
                    line = buf[1:prevind(buf, nl)]
                    buf = buf[nextind(buf, nl):end]
                    push!(raw_lines, line)
                    if !isempty(strip(line))
                        push!(lines, line)
                        push!(times, time() - t0)
                        if !isnothing(on_line)
                            should_continue = on_line(line)
                            if should_continue === false
                                # Mirror browser AbortController.abort() on a long-lived downlink
                                try
                                    close(io.stream)
                                catch
                                end
                                return
                            end
                        end
                    end
                end
            end
            if !isempty(strip(buf))
                push!(raw_lines, buf)
                push!(lines, buf)
                push!(times, time() - t0)
                !isnothing(on_line) && on_line(buf)
            end
        end
    catch err
        # Expected when we aborted a long-lived downlink via close(io.stream)
        isnothing(on_line) && rethrow(err)
    end

    return (
        status = status[],
        headers = Dict{String, String}(lowercase(k) => v for (k, v) in resp_headers[]),
        lines = lines,
        raw_lines = raw_lines,
        times = times,
    )
end

function _receive_ws_messages!(ws, out::Vector{Any})
    raw = HTTP.WebSockets.receive(ws)
    text = raw isa AbstractVector{UInt8} ? String(raw) : String(raw)
    parsed = JSON3.read(text)
    if parsed isa AbstractVector
        for item in parsed
            push!(out, item)
        end
    else
        push!(out, parsed)
    end
    return out
end

struct _Unserializable end
JSON3.StructTypes.StructType(::Type{_Unserializable}) = error("cannot be serialized")

@testset "Dash 4.5.2 WebSocket, Streaming, Compression, and Hidden Callbacks" begin

    @testset "Method ambiguity check" begin
        @test isempty(Test.detect_ambiguities(Dash))
    end

    @testset "Hidden callbacks and dependency spec" begin
        app = dash()
        app.layout = html_div([
            dcc_input(id = "in-1", value = "a"),
            html_div(id = "out-visible"),
            html_div(id = "out-hidden"),
            html_div(id = "out-explicit-false"),
            html_div(id = "out-ws-persistent"),
            html_div(id = "out-compressed"),
        ])

        callback!(app, Output("out-visible", "children"), Input("in-1", "value")) do v
            "vis:$v"
        end
        callback!(app, Output("out-hidden", "children"), Input("in-1", "value"); hidden = true) do v
            "hid:$v"
        end
        callback!(app, Output("out-explicit-false", "children"), Input("in-1", "value"); hidden = false) do v
            "exp:$v"
        end
        callback!(app, Output("out-ws-persistent", "children"), Input("in-1", "value"); websocket = true, persistent = true) do v
            "wsp:$v"
        end
        callback!(app, Output("out-compressed", "children"), Input("in-1", "value"); compress_payload = true, compress_threshold = 128) do v
            "cmp:$v"
        end

        handler = make_handler(app)
        deps_resp = Dash.HttpHelpers.handle(handler, HTTP.Request("GET", "/_dash-dependencies"))
        @test deps_resp.status == 200
        deps = JSON3.read(String(deps_resp.body))
        by_out = Dict(String(d.output) => d for d in deps)

        @test isnothing(by_out["out-visible.children"].hidden)
        @test by_out["out-visible.children"].websocket == false
        @test by_out["out-visible.children"].persistent == false
        @test by_out["out-visible.children"].compress_payload == false
        @test by_out["out-visible.children"].compress_threshold == 5000
        @test !haskey(by_out["out-visible.children"], :stream)

        @test by_out["out-hidden.children"].hidden == true
        @test by_out["out-explicit-false.children"].hidden == false
        @test by_out["out-ws-persistent.children"].websocket == true
        @test by_out["out-ws-persistent.children"].persistent == true
        @test by_out["out-compressed.children"].compress_payload == true
        @test by_out["out-compressed.children"].compress_threshold == 128

        # Hidden callbacks still execute normally
        cb_req = HTTP.Request(
            "POST",
            "/_dash-update-component",
            ["Content-Type" => "application/json"],
            Vector{UInt8}(JSON3.write((
                output = "out-hidden.children",
                outputs = (id = "out-hidden", property = "children"),
                inputs = [(id = "in-1", property = "value", value = "secret")],
                changedPropIds = ["in-1.value"],
            ))),
        )
        cb_resp = Dash.HttpHelpers.handle(handler, cb_req)
        @test cb_resp.status == 200
        parsed = JSON3.read(String(cb_resp.body))
        @test parsed.response["out-hidden"].children == "hid:secret"
    end

    @testset "config_html websocket & stream keys and worker script serving" begin
        # Default app (websocket_callbacks=false, stream_multiplexed=true)
        app = dash()
        app.layout = html_div(id = "root")
        handler = make_handler(app)
        idx = Dash.HttpHelpers.handle(handler, HTTP.Request("GET", "/"))
        @test idx.status == 200
        cfg = _extract_dash_config(String(idx.body))

        @test haskey(cfg, :end_id) && !isempty(String(cfg.end_id))
        @test cfg.websocket.enabled == false
        @test cfg.websocket.url == "/_dash-ws-callback"
        @test startswith(cfg.websocket.worker_url, "/_dash-component-suites/dash/dash-renderer/build/dash-ws-worker.v")
        @test endswith(cfg.websocket.worker_url, ".js")
        @test cfg.websocket.inactivity_timeout == 300_000
        @test cfg.websocket.heartbeat_interval == 30_000

        @test cfg.stream.enabled == true
        @test startswith(cfg.stream.worker_url, "/_dash-component-suites/dash/dash-renderer/build/dash-stream-worker.v")
        @test endswith(cfg.stream.worker_url, ".js")
        @test cfg.stream.mode == "stream"
        @test cfg.stream.poll_interval == 100

        # Bundled worker scripts are actually served from their fingerprinted URLs
        ws_worker_resp = Dash.HttpHelpers.handle(handler, HTTP.Request("GET", String(cfg.websocket.worker_url)))
        @test ws_worker_resp.status == 200
        @test occursin("javascript", lowercase(HTTP.header(ws_worker_resp, "Content-Type", "")))
        @test occursin("DashWSWorker", String(ws_worker_resp.body))

        stream_worker_resp = Dash.HttpHelpers.handle(handler, HTTP.Request("GET", String(cfg.stream.worker_url)))
        @test stream_worker_resp.status == 200
        @test occursin("javascript", lowercase(HTTP.header(stream_worker_resp, "Content-Type", "")))
        @test occursin("streamDownlink", String(stream_worker_resp.body))

        # Worker scripts remain served locally even when serve_locally = false (same-origin SharedWorker requirement)
        app_cdn = dash(
            serve_locally = false,
            websocket_callbacks = true,
            websocket_inactivity_timeout = 120_000,
            websocket_heartbeat_interval = 15_000,
            stream_multiplexed = false,
            url_base_pathname = "/sub/",
        )
        app_cdn.layout = html_div(id = "root")
        h_cdn = make_handler(app_cdn)
        idx_cdn = Dash.HttpHelpers.handle(h_cdn, HTTP.Request("GET", "/sub/"))
        @test idx_cdn.status == 200
        cfg_cdn = _extract_dash_config(String(idx_cdn.body))
        @test cfg_cdn.websocket.enabled == true
        @test cfg_cdn.websocket.url == "/sub/_dash-ws-callback"
        @test cfg_cdn.websocket.inactivity_timeout == 120_000
        @test cfg_cdn.websocket.heartbeat_interval == 15_000
        @test startswith(cfg_cdn.websocket.worker_url, "/sub/_dash-component-suites/dash/")
        @test cfg_cdn.stream.enabled == false
        @test !haskey(cfg_cdn.stream, :worker_url)

        ws_worker_cdn = Dash.HttpHelpers.handle(h_cdn, HTTP.Request("GET", String(cfg_cdn.websocket.worker_url)))
        @test ws_worker_cdn.status == 200
        @test occursin("DashWSWorker", String(ws_worker_cdn.body))
    end

    @testset "Request payload gzip decompression and size guard" begin
        original = Dict(
            "output" => "out.children",
            "inputs" => [Dict("id" => "a", "property" => "value", "value" => "hello-gzip")],
            "changedPropIds" => ["a.value"],
        )
        compressed = _gzip_json(original)
        decoded = Dash.decompress_payload(compressed)
        @test decoded.output == "out.children"
        @test decoded.inputs[1].value == "hello-gzip"

        # Max-size guard rejects oversized decompressed payload
        big_gz = _gzip_json(Dict("value" => repeat("x", 2000)))
        @test_throws Dash.PayloadDecompressionError Dash.decompress_payload(big_gz; max_size = 200)

        # Invalid, empty, truncated, trailing data, invalid JSON all raise PayloadDecompressionError
        @test_throws Dash.PayloadDecompressionError Dash.decompress_payload(UInt8[])
        @test_throws Dash.PayloadDecompressionError Dash.decompress_payload(Vector{UInt8}("not gzip at all"))
        @test_throws Dash.PayloadDecompressionError Dash.decompress_payload(compressed[1:end-4])
        @test_throws Dash.PayloadDecompressionError Dash.decompress_payload(vcat(compressed, Vector{UInt8}("trailing")))
        @test_throws Dash.PayloadDecompressionError Dash.decompress_payload(_gzip_bytes(Vector{UInt8}("not valid json")))

        # End-to-end live HTTP POST with Content-Encoding: gzip
        app = dash()
        app.layout = html_div([dcc_input(id = "in", value = ""), html_div(id = "out")])
        callback!(app, Output("out", "children"), Input("in", "value"); compress_payload = true, compress_threshold = 0) do v
            "len=$(length(v))"
        end

        _with_live_server(app) do base_url, _, _
            big_text = repeat("dash-julia-", 1000)
            payload = (
                output = "out.children",
                outputs = (id = "out", property = "children"),
                inputs = [(id = "in", property = "value", value = big_text)],
                changedPropIds = ["in.value"],
            )
            gz_body = _gzip_json(payload)
            @test length(gz_body) < length(big_text)

            r = HTTP.post(
                "$(base_url)/_dash-update-component",
                ["Content-Type" => "application/json", "Content-Encoding" => "gzip"],
                gz_body;
                retry = false,
                status_exception = false,
            )
            @test r.status == 200
            parsed = JSON3.read(String(r.body))
            @test parsed.response.out.children == "len=$(length(big_text))"

            # Malformed gzip body returns 400
            r_bad = HTTP.post(
                "$(base_url)/_dash-update-component",
                ["Content-Type" => "application/json", "Content-Encoding" => "gzip"],
                Vector{UInt8}("not-gzip");
                retry = false,
                status_exception = false,
            )
            @test r_bad.status == 400

            # So does any other body the renderer would never send, instead of an app error
            for body in ("{bad", "", "[]", "null", "5", "{}", "{\"output\": null}")
                r_plain = HTTP.post(
                    "$(base_url)/_dash-update-component", ["Content-Type" => "application/json"], body;
                    retry = false, status_exception = false,
                )
                @test r_plain.status == 400
                @test haskey(JSON3.read(String(r_plain.body)), :error)
            end
            r_gz_list = HTTP.post(
                "$(base_url)/_dash-update-component",
                ["Content-Type" => "application/json", "Content-Encoding" => "gzip"],
                _gzip_json([1, 2]);
                retry = false,
                status_exception = false,
            )
            @test r_gz_list.status == 400
        end
    end

    @testset "Streaming callback registration restrictions" begin
        app = dash()
        app.layout = html_div([dcc_input(id = "in", value = "x"), html_div(id = "o1"), html_div(id = "o2")])

        # Streaming + background forbidden
        @test_throws BackgroundCallbackError callback!(
            app, Output("o1", "children"), Input("in", "value");
            stream = true, background = true
        ) do emit, v
            emit(v)
        end

        # Streaming + api_endpoint forbidden
        @test_throws Dash.StreamCallbackError callback!(
            app, Output("o1", "children"), Input("in", "value");
            stream = true, api_endpoint = "/stream-api"
        ) do emit, v
            emit(v)
        end

        # Clientside + stream forbidden
        @test_throws Dash.StreamCallbackError callback!(
            "function(v){ return v; }",
            app, Output("o1", "children"), Input("in", "value");
            stream = true
        )

        # Clientside + websocket forbidden
        @test_throws ErrorException callback!(
            "function(v){ return v; }",
            app, Output("o1", "children"), Input("in", "value");
            websocket = true
        )

        # Arity check: stream=true expects (emit, inputs...)
        @test_throws ErrorException callback!(
            app, Output("o1", "children"), Input("in", "value");
            stream = true
        ) do v
            v
        end

        # Valid streaming callback sets stream=true in /_dash-dependencies
        callback!(app, Output("o1", "children"), Input("in", "value"); stream = true) do emit, v
            emit(v)
        end
        handler = make_handler(app)
        deps = JSON3.read(String(Dash.HttpHelpers.handle(handler, HTTP.Request("GET", "/_dash-dependencies")).body))
        @test deps[1].stream == true
    end

    @testset "Direct NDJSON live streaming over run_server" begin
        app = dash(stream_keepalive_interval = 120)
        app.layout = html_div([
            html_button("Go", id = "btn"),
            html_div(id = "out-inc"),
            html_div(id = "out-a"),
            html_div(id = "out-b"),
            html_div(id = "out-side"),
            html_div(id = "out-err"),
            html_div(id = "out-handled"),
            html_div(id = "out-prevent"),
            html_div(id = "out-keepalive"),
        ])

        # Incremental streaming with sleep between yields
        callback!(app, Output("out-inc", "children"), Input("btn", "n_clicks"); stream = true) do emit, n
            for i in 1:3
                emit("chunk-$(n)-$(i)")
                i < 3 && sleep(0.12)
            end
        end

        # Multi-output + no_update + set_props per-frame & trailing sideUpdate
        callback!(app, [Output("out-a", "children"), Output("out-b", "children")], Input("btn", "n_clicks"); stream = true) do emit, _
            set_props("out-side", (children = "side-1",))
            emit(("a1", no_update()))
            emit((no_update(), no_update())) # skipped: no output and no sideUpdate
            emit((no_update(), "b2"))
            set_props("out-side", (children = "side-final",))
        end

        # Unhandled error -> error terminal frame after partial yield
        callback!(app, Output("out-err", "children"), Input("btn", "n_clicks"); stream = true) do emit, _
            emit("before-boom")
            error("stream-boom")
        end

        # Handled error via on_error
        callback!(
            app, Output("out-handled", "children"), Input("btn", "n_clicks");
            stream = true,
            on_error = err -> "recovered: $(sprint(showerror, err))"
        ) do emit, _
            emit("step-1")
            error("recoverable")
        end

        # PreventUpdate mid-stream stops cleanly with done:true
        callback!(app, Output("out-prevent", "children"), Input("btn", "n_clicks"); stream = true) do emit, _
            emit("only-one")
            throw(PreventUpdate())
        end

        # Keepalive blank line emitted while callback thinks
        callback!(app, Output("out-keepalive", "children"), Input("btn", "n_clicks"); stream = true) do emit, _
            emit("start")
            sleep(0.32)
            emit("end")
        end

        _with_live_server(app) do base_url, _, _
            cb_url = "$(base_url)/_dash-update-component"

            # 1. Incremental arrival timing
            res_inc = _stream_post_ndjson(cb_url, (
                output = "out-inc.children",
                outputs = (id = "out-inc", property = "children"),
                inputs = [(id = "btn", property = "n_clicks", value = 7)],
                changedPropIds = ["btn.n_clicks"],
            ))
            @test res_inc.status == 200
            @test occursin("application/x-ndjson", res_inc.headers["content-type"])
            @test get(res_inc.headers, "x-accel-buffering", "") == "no"
            @test get(res_inc.headers, "cache-control", "") == "no-cache"
            frames = [JSON3.read(l) for l in res_inc.lines]
            @test length(frames) == 4
            @test frames[1].response["out-inc"].children == "chunk-7-1"
            @test frames[2].response["out-inc"].children == "chunk-7-2"
            @test frames[3].response["out-inc"].children == "chunk-7-3"
            @test frames[4].done == true
            # Frame 1 arrived meaningfully before frame 3 (true streaming, not buffered)
            @test (res_inc.times[3] - res_inc.times[1]) >= 0.15

            # 2. Multi-output + no_update + set_props
            res_multi = _stream_post_ndjson(cb_url, (
                output = "..out-a.children...out-b.children..",
                outputs = [
                    (id = "out-a", property = "children"),
                    (id = "out-b", property = "children"),
                ],
                inputs = [(id = "btn", property = "n_clicks", value = 1)],
                changedPropIds = ["btn.n_clicks"],
            ))
            @test res_multi.status == 200
            mframes = [JSON3.read(l) for l in res_multi.lines]
            @test length(mframes) == 4
            @test mframes[1].response["out-a"].children == "a1"
            @test !haskey(mframes[1].response, Symbol("out-b"))
            @test mframes[1].sideUpdate["out-side"].children == "side-1"
            @test mframes[2].response["out-b"].children == "b2"
            @test !haskey(mframes[2], :sideUpdate)
            @test mframes[3].sideUpdate["out-side"].children == "side-final"
            @test mframes[4].done == true

            # 3. Unhandled error emits error terminal frame
            res_err = _stream_post_ndjson(cb_url, (
                output = "out-err.children",
                outputs = (id = "out-err", property = "children"),
                inputs = [(id = "btn", property = "n_clicks", value = 1)],
                changedPropIds = ["btn.n_clicks"],
            ))
            eframes = [JSON3.read(l) for l in res_err.lines]
            @test length(eframes) == 2
            @test eframes[1].response["out-err"].children == "before-boom"
            @test eframes[2].done == true
            @test occursin("stream-boom", eframes[2].error.message)

            # 4. on_error recovery
            res_h = _stream_post_ndjson(cb_url, (
                output = "out-handled.children",
                outputs = (id = "out-handled", property = "children"),
                inputs = [(id = "btn", property = "n_clicks", value = 1)],
                changedPropIds = ["btn.n_clicks"],
            ))
            hframes = [JSON3.read(l) for l in res_h.lines]
            @test length(hframes) == 3
            @test hframes[1].response["out-handled"].children == "step-1"
            @test occursin("recovered:", hframes[2].response["out-handled"].children)
            @test hframes[3].done == true

            # 5. PreventUpdate mid-stream
            res_p = _stream_post_ndjson(cb_url, (
                output = "out-prevent.children",
                outputs = (id = "out-prevent", property = "children"),
                inputs = [(id = "btn", property = "n_clicks", value = 1)],
                changedPropIds = ["btn.n_clicks"],
            ))
            pframes = [JSON3.read(l) for l in res_p.lines]
            @test length(pframes) == 2
            @test pframes[1].response["out-prevent"].children == "only-one"
            @test pframes[2].done == true

            # 6. Keepalive blank lines emitted while quiet
            res_ka = _stream_post_ndjson(cb_url, (
                output = "out-keepalive.children",
                outputs = (id = "out-keepalive", property = "children"),
                inputs = [(id = "btn", property = "n_clicks", value = 1)],
                changedPropIds = ["btn.n_clicks"],
            ))
            @test any(l -> isempty(strip(l)), res_ka.raw_lines)
            ka_frames = [JSON3.read(l) for l in res_ka.lines]
            @test ka_frames[1].response["out-keepalive"].children == "start"
            @test ka_frames[2].response["out-keepalive"].children == "end"
            @test ka_frames[3].done == true
        end
    end

    @testset "StreamHub forgets pages, cancellations and finished streams" begin
        hub = Dash.StreamHub()
        for i in 1:50
            conn = "page$(i):dl"
            sub = Dash._hub_subscribe!(hub, conn, 0)
            Dash._hub_unsubscribe!(hub, conn, sub.sub, sub.token)
            Dash._hub_cancel_stream!(hub, conn, "r$(i)")  # arrives after the stream finished
        end
        live = Dash._hub_subscribe!(hub, "live:dl", 0)
        @test length(hub.downlinks) == 51

        # Recent records stay, old ones go, and a page that is still open always stays.
        Dash._cleanup_stale!(hub, time() + Dash._STREAM_TOPIC_TTL - 10)
        @test (length(hub.topics), length(hub.downlinks), length(hub.cancelled)) == (51, 51, 50)
        Dash._cleanup_stale!(hub, time() + Dash._STREAM_TOPIC_TTL + 10)
        @test collect(keys(hub.topics)) == ["live:dl"]
        @test collect(keys(hub.downlinks)) == ["live"]
        @test isempty(hub.cancelled)
        @test isopen(live.sub)

        # Streams that finish at once, and one cancelled before it started.
        app = dash()
        app.layout = html_div(id = "out")
        runs = Threads.Atomic{Int}(0)
        callback!(app, Output("out", "children"), Input("in", "value"); stream = true) do emit, _
            Threads.atomic_add!(runs, 1)
            emit("done")
        end
        cb = app.callbacks[Symbol("out.children")]
        hub = Dash._get_stream_hub(app)
        request = HTTP.Request("POST", "/_dash-update-component")
        config = _extract_dash_config(String(make_handler(app)(HTTP.Request("GET", "/")).body))
        request.target *= "?endId=$(HTTP.URIs.escapeuri(String(config.end_id)))&downlinkId=dl"
        conn = Dash.get_stream_connection_id(app, request)
        @test !isnothing(conn)
        outputs = [(id = "out", property = "children")]
        inputs = [(id = "in", property = "value", value = 1)]
        Dash._hub_cancel_stream!(hub, conn, "early")
        for id in ["early"; ["r$(i)" for i in 1:200]]
            resp = Dash._handle_stream_uplink!(
                app, cb, Symbol("out.children"), outputs, inputs, Any[], ["in.value"], request, id)
            @test resp.status == 200
        end
        @test timedwait(() -> lock(() -> isempty(hub.active_pumps), hub.lock), 20.0) === :ok
        @test runs[] >= 200
        @test isempty(hub.cancelled)
        frames = [JSON3.read(entry[2]) for entry in hub.topics[conn].buffer]
        @test !any(f -> f.rid == "early" && haskey(f.frame, :response), frames)
    end

    @testset "WebSocket connection forgets finished callbacks" begin
        active = Tuple{Task, Threads.Atomic{Bool}}[]
        gate = Channel{Nothing}(1)
        running = Threads.@spawn take!(gate)
        Dash._track_ws_callback!(active, running, Threads.Atomic{Bool}(false))
        for _ in 1:100
            finished = Threads.@spawn nothing
            wait(finished)
            Dash._track_ws_callback!(active, finished, Threads.Atomic{Bool}(false))
        end
        @test length(active) == 1 && active[1][1] === running
        put!(gate, nothing)
        wait(running)
    end

    @testset "Multiplexed streaming (StreamHub: uplink, downlink, replay, cancel, 403)" begin
        app = dash(stream_multiplexed = true, stream_keepalive_interval = 0)
        app.layout = html_div([
            html_button("Run", id = "btn"),
            html_div(id = "s1"),
            html_div(id = "s2"),
            html_div(id = "s-long"),
        ])

        callback!(app, Output("s1", "children"), Input("btn", "n_clicks"); stream = true) do emit, _
            for i in 1:2
                emit("s1-$i")
                sleep(0.04)
            end
        end
        callback!(app, Output("s2", "children"), Input("btn", "n_clicks"); stream = true) do emit, _
            for i in 1:2
                emit("s2-$i")
                sleep(0.04)
            end
        end
        cancelled_observed = Threads.Atomic{Bool}(false)
        callback!(app, Output("s-long", "children"), Input("btn", "n_clicks"); stream = true) do emit, _
            try
                for i in 1:50
                    emit("tick-$i")
                    sleep(0.03)
                end
            finally
                cancelled_observed[] = true
            end
        end

        _with_live_server(app) do base_url, _, _
            idx = HTTP.get("$(base_url)/"; retry = false)
            cfg = _extract_dash_config(String(idx.body))
            end_id = String(cfg.end_id)
            downlink_id = "dl-run-1"
            q = "endId=$(HTTP.URIs.escapeuri(end_id))&downlinkId=$(downlink_id)"
            mux_url = "$(base_url)/_dash-update-component?$(q)"

            # Forged or missing endId is refused with 403
            r_forged = HTTP.post(
                "$(base_url)/_dash-update-component?endId=forged~deadbeef&downlinkId=x",
                ["Content-Type" => "application/json"],
                JSON3.write((streamDownlink = (from = 0,),));
                retry = false,
                status_exception = false,
            )
            @test r_forged.status == 403

            r_missing = HTTP.post(
                "$(base_url)/_dash-update-component",
                ["Content-Type" => "application/json"],
                JSON3.write((
                    output = "s1.children",
                    outputs = (id = "s1", property = "children"),
                    inputs = [(id = "btn", property = "n_clicks", value = 1)],
                    changedPropIds = ["btn.n_clicks"],
                    streamConnection = (requestId = "req-unauth",),
                ));
                retry = false,
                status_exception = false,
            )
            @test r_missing.status == 403

            # Start two concurrent streams over the same multiplexed connection
            ack1 = HTTP.post(
                mux_url,
                ["Content-Type" => "application/json"],
                JSON3.write((
                    output = "s1.children",
                    outputs = (id = "s1", property = "children"),
                    inputs = [(id = "btn", property = "n_clicks", value = 1)],
                    changedPropIds = ["btn.n_clicks"],
                    streamConnection = (requestId = "req-1",),
                ));
                retry = false,
            )
            @test ack1.status == 200
            @test JSON3.read(String(ack1.body)) == Dict(:multi => true, :stream => true)

            ack2 = HTTP.post(
                mux_url,
                ["Content-Type" => "application/json"],
                JSON3.write((
                    output = "s2.children",
                    outputs = (id = "s2", property = "children"),
                    inputs = [(id = "btn", property = "n_clicks", value = 1)],
                    changedPropIds = ["btn.n_clicks"],
                    streamConnection = (requestId = "req-2",),
                ));
                retry = false,
            )
            @test ack2.status == 200

            # Open ONE downlink and receive interleaved frames + dones for both requests
            envelopes = Any[]
            done_rids = Set{String}()
            dl_res = _stream_post_ndjson(
                mux_url,
                (streamDownlink = (from = 0,),);
                on_line = line -> begin
                    env = JSON3.read(line)
                    push!(envelopes, env)
                    if get(env.frame, :done, false) === true
                        push!(done_rids, String(env.rid))
                    end
                    return length(done_rids) < 2
                end,
            )
            @test dl_res.status == 200
            @test "req-1" in done_rids && "req-2" in done_rids
            r1_vals = [e.frame.response.s1.children for e in envelopes if String(e.rid) == "req-1" && haskey(e.frame, :response)]
            r2_vals = [e.frame.response.s2.children for e in envelopes if String(e.rid) == "req-2" && haskey(e.frame, :response)]
            @test r1_vals == ["s1-1", "s1-2"]
            @test r2_vals == ["s2-1", "s2-2"]
            seqs = [Int(e.seq) for e in envelopes]
            @test issorted(seqs) && length(unique(seqs)) == length(seqs)

            # Cursor replay: opening a downlink from seq = 2 replays only envelopes with seq > 2
            replayed = Any[]
            max_seq = last(seqs)
            _stream_post_ndjson(
                mux_url,
                (streamDownlink = (from = 2,),);
                on_line = line -> begin
                    env = JSON3.read(line)
                    push!(replayed, env)
                    return Int(env.seq) < max_seq
                end,
            )
            @test all(Int(e.seq) > 2 for e in replayed)
            @test length(replayed) == length(envelopes) - 2

            # streamCancel terminates a long-running pump early
            q_cancel = "endId=$(HTTP.URIs.escapeuri(end_id))&downlinkId=dl-cancel"
            cancel_url = "$(base_url)/_dash-update-component?$(q_cancel)"
            ack_long = HTTP.post(
                cancel_url,
                ["Content-Type" => "application/json"],
                JSON3.write((
                    output = "s-long.children",
                    outputs = (id = "s-long", property = "children"),
                    inputs = [(id = "btn", property = "n_clicks", value = 1)],
                    changedPropIds = ["btn.n_clicks"],
                    streamConnection = (requestId = "req-long",),
                ));
                retry = false,
            )
            @test ack_long.status == 200
            sleep(0.08)

            cancel_resp = HTTP.post(
                cancel_url,
                ["Content-Type" => "application/json"],
                JSON3.write((streamCancel = (requestId = "req-long",),));
                retry = false,
            )
            @test cancel_resp.status == 200
            @test JSON3.read(String(cancel_resp.body)) == Dict(:multi => true, :stream => true, :cancelled => true)

            # Wait for pump to wind down cleanly
            for _ in 1:60
                cancelled_observed[] && break
                sleep(0.05)
            end
            @test cancelled_observed[]
        end
    end

    @testset "A browser that stops reading only holds up its own streams" begin
        app = dash()
        app.layout = html_div([html_button("Run", id = "btn"), html_div(id = "burst")])
        finished = Threads.Atomic{Int}(0)
        callback!(app, Output("burst", "children"), Input("btn", "n_clicks"); stream = true) do emit, n
            foreach(i -> emit(string(i, ":", "x"^4000)), 1:n)
            Threads.atomic_add!(finished, 1)
        end

        _with_live_server(app) do base_url, _, port
            connection() = "/_dash-update-component?endId=" * HTTP.URIs.escapeuri(Dash._mint_end_id(app))
            start_stream(target, request_id, n) = HTTP.post(
                base_url * target,
                ["Content-Type" => "application/json"],
                JSON3.write((
                    output = "burst.children",
                    outputs = (id = "burst", property = "children"),
                    inputs = [(id = "btn", property = "n_clicks", value = n)],
                    changedPropIds = ["btn.n_clicks"],
                    streamConnection = (requestId = request_id,),
                ));
                retry = false,
            )
            function read_stream(target, from = 0)
                values, last_seq, done = String[], from, false
                _stream_post_ndjson(base_url * target, (streamDownlink = (from = from,),); on_line = line -> begin
                    env = JSON3.read(line)
                    last_seq = Int(env.seq)
                    done = get(env.frame, :done, false) === true
                    done || push!(values, first(split(env.frame.response.burst.children, ':')))
                    return !done
                end)
                return (values = values, last_seq = last_seq, done = done)
            end

            # A burst longer than the queue and the replay buffer reaches a reading browser whole.
            reading = connection()
            reader = @async read_stream(reading)
            sleep(0.3)
            start_stream(reading, "burst", 3000)
            @test timedwait(() -> istaskdone(reader), 30) === :ok
            @test fetch(reader).values == string.(1:3000)

            # Open a downlink and never read from it.
            stalled = connection()
            socket = Sockets.connect("127.0.0.1", port)
            body = JSON3.write((streamDownlink = (from = 0,),))
            write(socket, "POST $(stalled) HTTP/1.1\r\nHost: 127.0.0.1\r\nContent-Type: application/json\r\n",
                  "Content-Length: $(sizeof(body))\r\n\r\n", body)
            sleep(0.3)
            start_stream(stalled, "stalled", 3000)
            hub = Dash._get_stream_hub(app)
            topic = hub.topics[Dash._unsign_token(app.signing_secret, "end", HTTP.URIs.unescapeuri(last(split(stalled, "endId="))))]
            # Reading fields without the lock on purpose: the lock is what used to be stuck.
            @test timedwait(() -> any(Dash._subscriber_full, copy(topic.subscribers)), 10) === :ok

            # Meanwhile another browser streams normally.
            other = connection()
            other_reader = @async begin
                start_stream(other, "other", 3)
                read_stream(other)
            end
            @test timedwait(() -> istaskdone(other_reader), 4) === :ok
            istaskdone(other_reader) && @test fetch(other_reader).values == ["1", "2", "3"]

            # The stalled downlink is dropped, its callback finishes, and nothing stays locked.
            @test timedwait(() -> finished[] == 3, Dash._STREAM_SLOW_CLIENT_GRACE + 10) === :ok
            close(socket)
            @test timedwait(() -> !islocked(hub.lock), 5) === :ok
        end
    end

    @testset "WebSocket callbacks over real run_server and HTTP.WebSockets client" begin
        app = dash(websocket_callbacks = false, websocket_batch_delay = 0.002)
        app.layout = html_div([
            dcc_input(id = "in-ws", value = "hello"),
            html_div(id = "out-ws"),
            html_div(id = "out-http-only"),
            html_div(id = "out-ws-prevent"),
            html_div(id = "out-ws-err"),
            html_div(id = "out-ws-stream"),
            html_div(id = "out-ws-bidi"),
            html_div(id = "side-target"),
        ])

        callback!(app, Output("out-ws", "children"), Input("in-ws", "value"); websocket = true) do v
            set_props("side-target", (children = "from-ws:$v",))
            return "ws:$v"
        end

        callback!(app, Output("out-http-only", "children"), Input("in-ws", "value")) do v
            return "http:$v"
        end

        callback!(app, Output("out-ws-prevent", "children"), Input("in-ws", "value"); websocket = true) do _
            throw(PreventUpdate())
        end

        callback!(app, Output("out-ws-err", "children"), Input("in-ws", "value"); websocket = true) do _
            error("ws-kaboom")
        end

        callback!(app, Output("out-ws-stream", "children"), Input("in-ws", "value"); websocket = true, stream = true) do emit, v
            for i in 1:3
                emit("ws-stream-$(v)-$(i)")
                i < 3 && sleep(0.06)
            end
        end

        callback!(app, Output("out-ws-bidi", "children"), Input("in-ws", "value"); websocket = true) do v
            ws_cb = Dash.websocket_context()
            @assert !isnothing(ws_cb)
            Dash.ws_set_prop(ws_cb, "side-target", "title", "pushed-live")
            cur = Dash.ws_get_prop(ws_cb, "in-ws", "value"; timeout = 5.0, path = ["nested", 0])
            return "bidi:$(v):$(cur)"
        end

        _with_live_server(app) do base_url, ws_base_url, port
            ws_url = "$(ws_base_url)/_dash-ws-callback"
            same_origin = "http://127.0.0.1:$(port)"

            # 1. Origin validation rejects missing and cross-origin handshakes (403)
            @test _ws_handshake_status(base_url) == 403

            @test _ws_handshake_status(base_url, "Origin" => "http://evil.example.com") == 403

            # 2. Same-origin persistent WebSocket session exercising the full renderer protocol
            _open_ws(ws_url; headers = ["Origin" => same_origin]) do ws
                # a) Heartbeat -> heartbeat_ack
                HTTP.WebSockets.send(ws, JSON3.write((type = "heartbeat",)))
                msgs = Any[]
                _receive_ws_messages!(ws, msgs)
                @test length(msgs) == 1
                @test msgs[1].type == "heartbeat_ack"

                # b) Per-callback websocket=true request -> callback_response with data & sideUpdate
                HTTP.WebSockets.send(ws, JSON3.write((
                    type = "callback_request",
                    rendererId = "r-1",
                    requestId = "r-1-1",
                    payload = (
                        output = "out-ws.children",
                        outputs = (id = "out-ws", property = "children"),
                        inputs = [(id = "in-ws", property = "value", value = "world")],
                        state = Any[],
                        changedPropIds = ["in-ws.value"],
                    ),
                )))
                msgs = Any[]
                _receive_ws_messages!(ws, msgs)
                @test msgs[1].type == "callback_response"
                @test msgs[1].rendererId == "r-1"
                @test msgs[1].requestId == "r-1-1"
                @test msgs[1].payload.status == "ok"
                @test msgs[1].payload.data.multi == true
                @test msgs[1].payload.data.response["out-ws"].children == "ws:world"
                @test msgs[1].payload.data.sideUpdate["side-target"].children == "from-ws:world"

                # c) Non-websocket callback rejected when global websocket_callbacks=false
                HTTP.WebSockets.send(ws, JSON3.write((
                    type = "callback_request",
                    rendererId = "r-1",
                    requestId = "r-1-2",
                    payload = (
                        output = "out-http-only.children",
                        outputs = (id = "out-http-only", property = "children"),
                        inputs = [(id = "in-ws", property = "value", value = "nope")],
                        state = Any[],
                        changedPropIds = ["in-ws.value"],
                    ),
                )))
                msgs = Any[]
                _receive_ws_messages!(ws, msgs)
                @test msgs[1].type == "callback_response"
                @test msgs[1].requestId == "r-1-2"
                @test msgs[1].payload.status == "error"
                @test occursin("websocket=true", msgs[1].payload.message)

                # d) PreventUpdate -> status="prevent_update"
                HTTP.WebSockets.send(ws, JSON3.write((
                    type = "callback_request",
                    rendererId = "r-1",
                    requestId = "r-1-3",
                    payload = (
                        output = "out-ws-prevent.children",
                        outputs = (id = "out-ws-prevent", property = "children"),
                        inputs = [(id = "in-ws", property = "value", value = "skip")],
                        state = Any[],
                        changedPropIds = ["in-ws.value"],
                    ),
                )))
                msgs = Any[]
                _receive_ws_messages!(ws, msgs)
                @test msgs[1].payload.status == "prevent_update"

                # e) Callback error -> status="error"
                HTTP.WebSockets.send(ws, JSON3.write((
                    type = "callback_request",
                    rendererId = "r-1",
                    requestId = "r-1-4",
                    payload = (
                        output = "out-ws-err.children",
                        outputs = (id = "out-ws-err", property = "children"),
                        inputs = [(id = "in-ws", property = "value", value = "boom")],
                        state = Any[],
                        changedPropIds = ["in-ws.value"],
                    ),
                )))
                msgs = Any[]
                _receive_ws_messages!(ws, msgs)
                @test msgs[1].payload.status == "error"
                @test occursin("ws-kaboom", msgs[1].payload.message)

                # f) Streaming callback over WebSocket: intermediate frames + terminal done
                HTTP.WebSockets.send(ws, JSON3.write((
                    type = "callback_request",
                    rendererId = "r-1",
                    requestId = "r-1-5",
                    payload = (
                        output = "out-ws-stream.children",
                        outputs = (id = "out-ws-stream", property = "children"),
                        inputs = [(id = "in-ws", property = "value", value = "live")],
                        state = Any[],
                        changedPropIds = ["in-ws.value"],
                    ),
                )))
                stream_msgs = Any[]
                stream_times = Float64[]
                t0 = time()
                while true
                    batch = Any[]
                    _receive_ws_messages!(ws, batch)
                    for m in batch
                        if m.type == "callback_response" && m.requestId == "r-1-5"
                            push!(stream_msgs, m)
                            push!(stream_times, time() - t0)
                        end
                    end
                    if !isempty(stream_msgs) && get(last(stream_msgs).payload, :done, false) === true
                        break
                    end
                end
                @test length(stream_msgs) == 4
                @test stream_msgs[1].payload.status == "ok" && stream_msgs[1].payload.stream == true
                @test !get(stream_msgs[1].payload, :done, false)
                @test stream_msgs[1].payload.data.response["out-ws-stream"].children == "ws-stream-live-1"
                @test stream_msgs[2].payload.data.response["out-ws-stream"].children == "ws-stream-live-2"
                @test stream_msgs[3].payload.data.response["out-ws-stream"].children == "ws-stream-live-3"
                @test stream_msgs[4].payload.status == "ok" && stream_msgs[4].payload.stream == true && stream_msgs[4].payload.done == true
                @test (stream_times[3] - stream_times[1]) >= 0.08

                # g) Bidirectional ws_set_prop + ws_get_prop roundtrip
                HTTP.WebSockets.send(ws, JSON3.write((
                    type = "callback_request",
                    rendererId = "r-1",
                    requestId = "r-1-6",
                    payload = (
                        output = "out-ws-bidi.children",
                        outputs = (id = "out-ws-bidi", property = "children"),
                        inputs = [(id = "in-ws", property = "value", value = "ping")],
                        state = Any[],
                        changedPropIds = ["in-ws.value"],
                    ),
                )))
                saw_set_props = false
                saw_get_props = false
                bidi_done = nothing
                while isnothing(bidi_done)
                    batch = Any[]
                    _receive_ws_messages!(ws, batch)
                    for m in batch
                        if m.type == "set_props"
                            saw_set_props = (m.payload.componentId == "side-target" && m.payload.props.title == "pushed-live")
                        elseif m.type == "get_props_request"
                            saw_get_props = (
                                m.payload.componentId == "in-ws" &&
                                collect(m.payload.properties) == ["value"] &&
                                collect(m.payload.path) == Any["nested", 0]
                            )
                            HTTP.WebSockets.send(ws, JSON3.write((
                                type = "get_props_response",
                                rendererId = "r-1",
                                requestId = String(m.requestId),
                                payload = (value = "client-answer",),
                            )))
                        elseif m.type == "callback_response" && m.requestId == "r-1-6"
                            bidi_done = m
                        end
                    end
                end
                @test saw_set_props
                @test saw_get_props
                @test bidi_done.payload.status == "ok"
                @test bidi_done.payload.data.response["out-ws-bidi"].children == "bidi:ping:client-answer"
            end
        end
    end

    @testset "Global websocket_callbacks = true and websocket_allowed_origins" begin
        app = dash(
            websocket_callbacks = true,
            websocket_allowed_origins = ["http://allowed.example.com", "http://localhost:*"],
        )
        app.layout = html_div([dcc_input(id = "x", value = "1"), html_div(id = "y")])
        callback!(app, Output("y", "children"), Input("x", "value")) do v
            "global-ws:$v"
        end

        _with_live_server(app) do _, ws_base_url, _
            ws_url = "$(ws_base_url)/_dash-ws-callback"
            # Allowed explicit cross-origin succeeds
            _open_ws(ws_url; headers = ["Origin" => "http://allowed.example.com"]) do ws
                HTTP.WebSockets.send(ws, JSON3.write((
                    type = "callback_request",
                    rendererId = "r-g",
                    requestId = "r-g-1",
                    payload = (
                        output = "y.children",
                        outputs = (id = "y", property = "children"),
                        inputs = [(id = "x", property = "value", value = "42")],
                        state = Any[],
                        changedPropIds = ["x.value"],
                    ),
                )))
                msgs = Any[]
                _receive_ws_messages!(ws, msgs)
                @test msgs[1].payload.status == "ok"
                @test msgs[1].payload.data.response.y.children == "global-ws:42"
            end

            # Wildcard port origin succeeds
            _open_ws(ws_url; headers = ["Origin" => "http://localhost:9999"]) do ws
                HTTP.WebSockets.send(ws, JSON3.write((type = "heartbeat",)))
                msgs = Any[]
                _receive_ws_messages!(ws, msgs)
                @test msgs[1].type == "heartbeat_ack"
            end
        end
    end

    @testset "WebSocket callbacks always answer" begin
        app = dash(websocket_callbacks = true)
        app.layout = html_div([dcc_input(id = "x"), html_div(id = "y")])
        callback!(app, Output("y", "children"), Input("x", "value")) do v
            v == "nan" ? [1.0, NaN] : _Unserializable()
        end

        _with_live_server(app) do _, ws_base_url, port
            _open_ws("$(ws_base_url)/_dash-ws-callback"; headers = ["Origin" => "http://127.0.0.1:$(port)"]) do ws
                function ask(value)
                    HTTP.WebSockets.send(ws, JSON3.write((
                        type = "callback_request", rendererId = "r", requestId = value,
                        payload = (
                            output = "y.children", outputs = (id = "y", property = "children"),
                            inputs = [(id = "x", property = "value", value = value)],
                            changedPropIds = ["x.value"],
                        ),
                    )))
                    msgs = Any[]
                    reply = @async _receive_ws_messages!(ws, msgs)
                    @test timedwait(() -> istaskdone(reply), 10) === :ok
                    return isempty(msgs) ? nothing : only(msgs)
                end

                bad = ask("bad")
                @test !isnothing(bad) && bad.requestId == "bad"
                @test !isnothing(bad) && bad.payload.status == "error"
                @test !isnothing(bad) && occursin("cannot be serialized", bad.payload.message)
                nan = ask("nan")
                @test !isnothing(nan) && nan.payload.status == "ok"
                @test !isnothing(nan) && nan.payload.data.response.y.children == [1.0, nothing]
            end
        end
    end

end
