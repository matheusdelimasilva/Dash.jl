using Test
using Dash
import Dash: HTTP, JSON3, SHA, Sockets

function _free_port()
    probe = Sockets.listen(Sockets.localhost, 0)
    port = Int(Sockets.getsockname(probe)[2])
    close(probe)
    return port
end

function _with_live_server(f, app)
    port = _free_port()
    base_url = "http://127.0.0.1:$(port)"
    server_task = @async run_server(app, "127.0.0.1", port)

    ready = false
    for _ in 1:200
        try
            r = HTTP.get("$(base_url)/_dash-dependencies"; retry = false, readtimeout = 2)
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
        return f(base_url)
    finally
        try
            schedule(server_task, InterruptException(); error = true)
            wait(server_task)
        catch
        end
    end
end

function _http_post_cb(base_url::String, payload; query::String = "", headers = Pair{String, String}[])
    url = isempty(query) ? "$(base_url)/_dash-update-component" : "$(base_url)/_dash-update-component?$(query)"
    req_headers = vcat(["Content-Type" => "application/json"], headers)
    return HTTP.post(url, req_headers, JSON3.write(payload); status_exception = false, retry = false)
end

# Copy dash-renderer's poll body (inputs and state values cleared to null).
function _poll_payload(payload)
    d = JSON3.read(JSON3.write(payload), Dict{String, Any})
    if haskey(d, "inputs") && d["inputs"] isa AbstractVector
        for item in d["inputs"]
            item isa AbstractDict && (item["value"] = nothing)
        end
    end
    if haskey(d, "state") && d["state"] isa AbstractVector
        for item in d["state"]
            item isa AbstractDict && (item["value"] = nothing)
        end
    end
    return d
end

function _poll_until_done(base_url::String, payload, cache_key::String, job_id::String;
                          poll_interval::Float64 = 0.03, timeout::Float64 = 10.0)
    poll_body = _poll_payload(payload)
    query = "cacheKey=$(HTTP.URIs.escapeuri(cache_key))&job=$(HTTP.URIs.escapeuri(job_id))"
    t0 = time()
    progress_events = Any[]
    side_update_events = Any[]
    polls = 0
    while (time() - t0) < timeout
        polls += 1
        resp = _http_post_cb(base_url, poll_body; query = query)
        if resp.status == 204 || resp.status >= 400
            return (resp = resp, body = nothing, progress = progress_events, side_updates = side_update_events, polls = polls)
        end
        data = JSON3.read(String(resp.body))
        haskey(data, :progress) && push!(progress_events, data.progress)
        haskey(data, :sideUpdate) && push!(side_update_events, data.sideUpdate)
        if haskey(data, :response)
            return (resp = resp, body = data, progress = progress_events, side_updates = side_update_events, polls = polls)
        end
        sleep(poll_interval)
    end
    error("Background callback polling timed out after $(timeout)s")
end

@testset "Dash 4.5.2 Background Callbacks" begin

    @testset "Registration, validation, and /_dash-dependencies spec" begin
        app = dash()
        app.layout = html_div([
            html_button("Run", id = "run-btn"),
            html_button("Cancel", id = "cancel-btn"),
            html_div(id = "prog"),
            html_div(id = "prog-max"),
            html_div(id = "out1"),
            html_div(id = "out2"),
            html_div(id = "out3"),
            html_div(id = "status"),
            dcc_input(id = "in-a", value = "a"),
            dcc_input(id = "in-b", value = "b")
        ])

        # 1. Standard positional form with running, progress, progress_default, cancel, interval
        callback!(
            app,
            Output("out1", "children"),
            Input("run-btn", "n_clicks"),
            State("in-a", "value");
            background = true,
            interval = 250,
            progress = [Output("prog", "children"), Output("prog-max", "children")],
            progress_default = ["0", "100"],
            cancel = [Input("cancel-btn", "n_clicks")],
            running = [
                (Output("run-btn", "disabled"), true, false),
                (Output("cancel-btn", "disabled"), false, true)
            ]
        ) do set_progress, n, s
            set_progress(("50", "100"))
            return "out1:$n:$s"
        end

        # 2. Flat form with single Output progress and single Input cancel
        callback!(
            app,
            Output("out2", "children"),
            Input("in-a", "value");
            background = true,
            interval = 100,
            progress = Output("prog", "children"),
            progress_default = "idle",
            cancel = Input("cancel-btn", "n_clicks")
        ) do set_progress, v
            set_progress("working")
            return "out2:$v"
        end

        # 3. No-output positional form
        callback!(
            app,
            Input("in-b", "value");
            background = true,
            interval = 150
        ) do v
            set_props("status", (children = "side:$v",))
            return nothing
        end

        # 4. Normal callback (non-background)
        callback!(app, Output("out3", "children"), Input("in-a", "value")) do v
            return "normal:$v"
        end

        handler = make_handler(app)
        deps_resp = Dash.HttpHelpers.handle(handler, HTTP.Request("GET", "/_dash-dependencies"))
        @test deps_resp.status == 200
        deps = JSON3.read(String(deps_resp.body))
        by_out = Dict(d.output => d for d in deps)

        # Background spec + running spec on out1
        s1 = by_out["out1.children"]
        @test haskey(s1, :background)
        @test s1.background.interval == 250
        @test haskey(s1, :running)
        @test s1.running.running[Symbol("run-btn.disabled")] == true
        @test s1.running.runningOff[Symbol("run-btn.disabled")] == false
        @test s1.running.running[Symbol("cancel-btn.disabled")] == false
        @test s1.running.runningOff[Symbol("cancel-btn.disabled")] == true

        # Flat form background spec
        s2 = by_out["out2.children"]
        @test s2.background.interval == 100

        # No-output background spec
        no_out_id = bytes2hex(SHA.sha256("in-b.value"))
        s_no = by_out[no_out_id]
        @test s_no.no_output == true
        @test s_no.background.interval == 150

        # Normal callback has no background key
        @test !haskey(by_out["out3.children"], :background)

        # Auto-registered cancel callback exists once (even though two callbacks shared cancel-btn)
        @test haskey(by_out, "cancel-btn.id")
        sc = by_out["cancel-btn.id"]
        @test sc.prevent_initial_call == true
        @test length(sc.inputs) == 1
        @test sc.inputs[1].id == "cancel-btn"
        @test sc.inputs[1].property == "n_clicks"

        # Validation errors
        app_err = dash()
        app_err.layout = html_div([dcc_input(id = "x"), html_div(id = "y")])

        # Clientside background rejected
        @test_throws ErrorException callback!(
            "function(x){return x;}", app_err, Output("y", "children"), Input("x", "value");
            background = true
        )
        # Missing set_progress arg when progress is set
        @test_throws ErrorException callback!(
            app_err, Output("y", "children"), Input("x", "value");
            background = true, progress = Output("p", "children")
        ) do x
            x
        end
        # Wildcards in progress or cancel rejected
        @test_throws ErrorException callback!(
            app_err, Output("y", "children"), Input("x", "value");
            background = true, progress = Output((type = "p", index = MATCH), "children")
        ) do set_progress, x
            x
        end
        @test_throws ErrorException callback!(
            app_err, Output("y", "children"), Input("x", "value");
            background = true, cancel = Input((type = "c", index = ALL), "n_clicks")
        ) do x
            x
        end
        # progress_default mismatch or without progress
        @test_throws ErrorException callback!(
            app_err, Output("y", "children"), Input("x", "value");
            background = true, progress_default = 0
        ) do x
            x
        end
        @test_throws ErrorException callback!(
            app_err, Output("y", "children"), Input("x", "value");
            background = true,
            progress = [Output("p1", "children"), Output("p2", "children")],
            progress_default = [0]
        ) do set_progress, x
            x
        end
        # Negative interval
        @test_throws ErrorException callback!(
            app_err, Output("y", "children"), Input("x", "value");
            background = true, interval = -1
        ) do x
            x
        end
        # Invalid manager
        @test_throws ErrorException callback!(
            app_err, Output("y", "children"), Input("x", "value");
            background = true, manager = "not-a-manager"
        ) do x
            x
        end

        # Zero method ambiguities
        @test isempty(Test.detect_ambiguities(Dash))
    end

    @testset "Live HTTP polling: progress, sideUpdate (set_props), multi-output, no-output, PreventUpdate, errors" begin
        gate_step1 = Base.Event()
        gate_step2 = Base.Event()
        gate_side = Base.Event()
        gate_side_finish = Base.Event()
        err_runs = Threads.Atomic{Int}(0)

        app = dash()
        app.layout = html_div([
            html_button("Go", id = "go-btn"),
            html_button("Stop", id = "stop-btn"),
            dcc_input(id = "in-multi", value = "m"),
            dcc_input(id = "in-noout", value = "n"),
            dcc_input(id = "in-prev", value = "p"),
            dcc_input(id = "in-err", value = "e"),
            dcc_input(id = "in-err-raw", value = "e2"),
            html_div(id = "out-prog"),
            html_div(id = "p-val"),
            html_div(id = "p-max"),
            html_div(id = "banner"),
            html_div(id = "m1"),
            html_div(id = "m2"),
            html_div(id = "out-prev"),
            html_div(id = "out-err"),
            html_div(id = "out-err-raw")
        ])

        # Progress + mid-flight set_props + progress_default + cancel
        callback!(
            app,
            Output("out-prog", "children"),
            Input("go-btn", "n_clicks");
            background = true,
            interval = 50,
            progress = [Output("p-val", "children"), Output("p-max", "children")],
            progress_default = [0, 10],
            cancel = Input("stop-btn", "n_clicks")
        ) do set_progress, n
            set_progress((3, 10))
            set_props("banner", (children = "mid-step",))
            notify(gate_step1)
            wait(gate_step2)
            set_progress((10, 10))
            set_props("banner", (children = "final-step",))
            return "completed:$n"
        end

        # Multi-output with partial no_update
        callback!(
            app,
            [Output("m1", "children"), Output("m2", "children")],
            Input("in-multi", "value");
            background = true,
            interval = 30
        ) do v
            sleep(0.05)
            v == "partial" && return ("only-m1", no_update())
            return ("m1:$v", "m2:$v")
        end

        # No-output background callback using set_props mid-flight
        callback!(
            app,
            Input("in-noout", "value");
            background = true,
            interval = 30
        ) do v
            if v == "silent"
                return nothing
            end
            set_props("banner", (children = "no-out-mid:$v",))
            notify(gate_side)
            wait(gate_side_finish)
            return nothing
        end

        # PreventUpdate in background callback
        callback!(
            app,
            Output("out-prev", "children"),
            Input("in-prev", "value");
            background = true,
            interval = 30
        ) do v
            sleep(0.03)
            v == "prevent" && throw(PreventUpdate())
            return no_update()
        end

        # Background error with on_error
        callback!(
            app,
            Output("out-err", "children"),
            Input("in-err", "value");
            background = true,
            interval = 30,
            on_error = err -> begin
                set_props("banner", (children = "err-banner:$(err.msg)",))
                return "recovered:$(err.msg)"
            end
        ) do v
            error("bg-boom:$v")
        end

        # Background error without on_error (also verify errors are NOT cached)
        callback!(
            app,
            Output("out-err-raw", "children"),
            Input("in-err-raw", "value");
            background = true,
            cache = true,
            interval = 30
        ) do v
            n = Threads.atomic_add!(err_runs, 1) + 1
            n == 1 && error("transient-fail")
            return "ok-on-retry:$v"
        end

        _with_live_server(app) do base_url
            # 1. Progress + mid-flight set_props + progressDefault + cancel metadata
            payload = (
                output = "out-prog.children",
                outputs = (id = "out-prog", property = "children"),
                changedPropIds = ["go-btn.n_clicks"],
                inputs = [(id = "go-btn", property = "n_clicks", value = 1)]
            )
            r0 = _http_post_cb(base_url, payload)
            @test r0.status == 200
            b0 = JSON3.read(String(r0.body))
            @test haskey(b0, :cacheKey) && !isempty(b0.cacheKey)
            @test haskey(b0, :job) && !isempty(b0.job)
            @test !haskey(b0, :response)
            @test b0.progressDefault[Symbol("p-val.children")] == 0
            @test b0.progressDefault[Symbol("p-max.children")] == 10
            @test length(b0.cancel) == 1
            @test b0.cancel[1].id == "stop-btn"
            @test b0.cancel[1].property == "n_clicks"

            # Wait until background task hits step 1, then poll mid-flight
            wait(gate_step1)
            q = "cacheKey=$(b0.cacheKey)&job=$(b0.job)"
            r_mid = _http_post_cb(base_url, _poll_payload(payload); query = q)
            @test r_mid.status == 200
            b_mid = JSON3.read(String(r_mid.body))
            @test !haskey(b_mid, :response)
            @test b_mid.multi == true
            @test b_mid.progress[Symbol("p-val.children")] == 3
            @test b_mid.progress[Symbol("p-max.children")] == 10
            @test b_mid.sideUpdate.banner.children == "mid-step"

            # Second mid-flight poll before release should not resend consumed progress/sideUpdate
            r_mid2 = _http_post_cb(base_url, _poll_payload(payload); query = q)
            @test r_mid2.status == 200
            b_mid2 = JSON3.read(String(r_mid2.body))
            @test !haskey(b_mid2, :response)
            @test !haskey(b_mid2, :progress)
            @test !haskey(b_mid2, :sideUpdate)

            # Release task to finish
            notify(gate_step2)
            done = _poll_until_done(base_url, payload, String(b0.cacheKey), String(b0.job))
            @test done.resp.status == 200
            @test done.body.response[Symbol("out-prog")].children == "completed:1"
            # A poll can land between the last set_props and the return, so the final frame may not carry it.
            @test done.side_updates[end].banner.children == "final-step"
            @test !isempty(done.progress)
            @test done.progress[end][Symbol("p-val.children")] == 10

            # 2. Multi-output (full + partial no_update)
            mp1 = (
                output = "..m1.children...m2.children..",
                outputs = [(id = "m1", property = "children"), (id = "m2", property = "children")],
                changedPropIds = ["in-multi.value"],
                inputs = [(id = "in-multi", property = "value", value = "both")]
            )
            mr0 = JSON3.read(String(_http_post_cb(base_url, mp1).body))
            md1 = _poll_until_done(base_url, mp1, String(mr0.cacheKey), String(mr0.job))
            @test md1.resp.status == 200
            @test md1.body.response.m1.children == "m1:both"
            @test md1.body.response.m2.children == "m2:both"

            mp2 = (
                output = "..m1.children...m2.children..",
                outputs = [(id = "m1", property = "children"), (id = "m2", property = "children")],
                changedPropIds = ["in-multi.value"],
                inputs = [(id = "in-multi", property = "value", value = "partial")]
            )
            mr2 = JSON3.read(String(_http_post_cb(base_url, mp2).body))
            md2 = _poll_until_done(base_url, mp2, String(mr2.cacheKey), String(mr2.job))
            @test md2.resp.status == 200
            @test md2.body.response.m1.children == "only-m1"
            @test !haskey(md2.body.response, :m2)

            # 3. No-output background callback: mid-flight sideUpdate then 204 on completion
            no_id = bytes2hex(SHA.sha256("in-noout.value"))
            np1 = (
                output = no_id,
                changedPropIds = ["in-noout.value"],
                inputs = [(id = "in-noout", property = "value", value = "hi")]
            )
            nr0 = JSON3.read(String(_http_post_cb(base_url, np1).body))
            wait(gate_side)
            nq = "cacheKey=$(nr0.cacheKey)&job=$(nr0.job)"
            n_mid = JSON3.read(String(_http_post_cb(base_url, _poll_payload(np1); query = nq).body))
            @test !haskey(n_mid, :response)
            @test n_mid.sideUpdate.banner.children == "no-out-mid:hi"
            notify(gate_side_finish)
            nd1 = _poll_until_done(base_url, np1, String(nr0.cacheKey), String(nr0.job))
            @test nd1.resp.status == 204

            # Silent no-output -> 204
            np2 = (
                output = no_id,
                changedPropIds = ["in-noout.value"],
                inputs = [(id = "in-noout", property = "value", value = "silent")]
            )
            nr2 = JSON3.read(String(_http_post_cb(base_url, np2).body))
            nd2 = _poll_until_done(base_url, np2, String(nr2.cacheKey), String(nr2.job))
            @test nd2.resp.status == 204

            # 4. PreventUpdate and no_update -> 204
            for v in ("prevent", "noupdate")
                pp = (
                    output = "out-prev.children",
                    outputs = (id = "out-prev", property = "children"),
                    changedPropIds = ["in-prev.value"],
                    inputs = [(id = "in-prev", property = "value", value = v)]
                )
                pr0 = JSON3.read(String(_http_post_cb(base_url, pp).body))
                pd = _poll_until_done(base_url, pp, String(pr0.cacheKey), String(pr0.job))
                @test pd.resp.status == 204
            end

            # 5. on_error recovery + set_props inside on_error
            ep = (
                output = "out-err.children",
                outputs = (id = "out-err", property = "children"),
                changedPropIds = ["in-err.value"],
                inputs = [(id = "in-err", property = "value", value = "bad")]
            )
            er0 = JSON3.read(String(_http_post_cb(base_url, ep).body))
            ed = _poll_until_done(base_url, ep, String(er0.cacheKey), String(er0.job))
            @test ed.resp.status == 200
            @test ed.body.response[Symbol("out-err")].children == "recovered:bg-boom:bad"
            @test ed.body.sideUpdate.banner.children == "err-banner:bg-boom:bad"

            # 6. Unhandled background error -> 500, NOT cached, retry succeeds
            ep_raw = (
                output = "out-err-raw.children",
                outputs = (id = "out-err-raw", property = "children"),
                changedPropIds = ["in-err-raw.value"],
                inputs = [(id = "in-err-raw", property = "value", value = "x")]
            )
            er_raw1 = JSON3.read(String(_http_post_cb(base_url, ep_raw).body))
            ed_raw1 = _poll_until_done(base_url, ep_raw, String(er_raw1.cacheKey), String(er_raw1.job))
            @test ed_raw1.resp.status == 500

            er_raw2 = JSON3.read(String(_http_post_cb(base_url, ep_raw).body))
            ed_raw2 = _poll_until_done(base_url, ep_raw, String(er_raw2.cacheKey), String(er_raw2.job))
            @test ed_raw2.resp.status == 200
            @test ed_raw2.body.response[Symbol("out-err-raw")].children == "ok-on-retry:x"
        end
    end

    @testset "Cancellation: cancel inputs, ?cancelJob, ?oldJob, and discarded results" begin
        started = Base.Event()
        allow_finish = Base.Event()
        task_finished = Base.Event()
        old_started = Base.Event()
        old_allow_finish = Base.Event()
        old_finished = Base.Event()
        runs = Threads.Atomic{Int}(0)

        app = dash()
        app.layout = html_div([
            html_button("Start", id = "start-btn"),
            html_button("Cancel", id = "cancel-btn"),
            dcc_input(id = "in-retrig", value = "1"),
            html_div(id = "out-c"),
            html_div(id = "out-retrig")
        ])

        callback!(
            app,
            Output("out-c", "children"),
            Input("start-btn", "n_clicks");
            background = true,
            cache = true,
            interval = 50,
            cancel = Input("cancel-btn", "n_clicks")
        ) do n
            run_no = Threads.atomic_add!(runs, 1) + 1
            if run_no == 1
                notify(started)
                wait(allow_finish)
                notify(task_finished)
                return "should-be-discarded"
            end
            return "fresh-run:$run_no:$n"
        end

        callback!(
            app,
            Output("out-retrig", "children"),
            Input("in-retrig", "value");
            background = true,
            interval = 50
        ) do v
            if v == "first"
                notify(old_started)
                wait(old_allow_finish)
                notify(old_finished)
                return "stale-first"
            end
            return "winner:$v"
        end

        _with_live_server(app) do base_url
            # 1. Start job, cancel via renderer's cancel-btn.id request with ?cancelJob=...
            p_start = (
                output = "out-c.children",
                outputs = (id = "out-c", property = "children"),
                changedPropIds = ["start-btn.n_clicks"],
                inputs = [(id = "start-btn", property = "n_clicks", value = 1)]
            )
            b0 = JSON3.read(String(_http_post_cb(base_url, p_start).body))
            wait(started)

            # Renderer sends POST to auto-registered cancel-btn.id with ?cancelJob=<job>
            p_cancel = (
                output = "cancel-btn.id",
                outputs = (id = "cancel-btn", property = "id"),
                changedPropIds = ["cancel-btn.n_clicks"],
                inputs = [(id = "cancel-btn", property = "n_clicks", value = 1)]
            )
            r_cancel = _http_post_cb(base_url, p_cancel; query = "cancelJob=$(b0.job)")
            @test r_cancel.status == 204

            # Next poll of the cancelled job MUST immediately return 204 (even before task wakes up)
            r_poll_cancelled = _http_post_cb(
                base_url, _poll_payload(p_start);
                query = "cacheKey=$(b0.cacheKey)&job=$(b0.job)"
            )
            @test r_poll_cancelled.status == 204

            # Now let the cancelled task finish and verify its result was discarded (not cached!)
            notify(allow_finish)
            wait(task_finished)
            sleep(0.05)

            # Polling again still returns 204
            r_poll_after = _http_post_cb(
                base_url, _poll_payload(p_start);
                query = "cacheKey=$(b0.cacheKey)&job=$(b0.job)"
            )
            @test r_poll_after.status == 204

            # Re-running with the EXACT same inputs must NOT return the discarded result from cache
            b1 = JSON3.read(String(_http_post_cb(base_url, p_start).body))
            done1 = _poll_until_done(base_url, p_start, String(b1.cacheKey), String(b1.job))
            @test done1.resp.status == 200
            @test done1.body.response[Symbol("out-c")].children == "fresh-run:2:1"

            # 2. Superseding via ?oldJob=<jobId>
            p_old = (
                output = "out-retrig.children",
                outputs = (id = "out-retrig", property = "children"),
                changedPropIds = ["in-retrig.value"],
                inputs = [(id = "in-retrig", property = "value", value = "first")]
            )
            bo1 = JSON3.read(String(_http_post_cb(base_url, p_old).body))
            wait(old_started)

            p_new = (
                output = "out-retrig.children",
                outputs = (id = "out-retrig", property = "children"),
                changedPropIds = ["in-retrig.value"],
                inputs = [(id = "in-retrig", property = "value", value = "second")]
            )
            bo2 = JSON3.read(String(_http_post_cb(base_url, p_new; query = "oldJob=$(bo1.job)").body))

            # Old job was cancelled -> poll returns 204
            r_old_poll = _http_post_cb(
                base_url, _poll_payload(p_old);
                query = "cacheKey=$(bo1.cacheKey)&job=$(bo1.job)"
            )
            @test r_old_poll.status == 204

            notify(old_allow_finish)
            wait(old_finished)

            # New job returns its result cleanly
            done_new = _poll_until_done(base_url, p_new, String(bo2.cacheKey), String(bo2.job))
            @test done_new.resp.status == 200
            @test done_new.body.response[Symbol("out-retrig")].children == "winner:second"
        end
    end

    @testset "Caching: cache=true, cache_by, cache_args_to_ignore, and manager-level caching" begin
        c_true_runs = Threads.Atomic{Int}(0)
        c_by_runs = Threads.Atomic{Int}(0)
        c_ign_runs = Threads.Atomic{Int}(0)
        c_mgr_runs = Threads.Atomic{Int}(0)
        epoch = Ref(1)

        app = dash()
        app.layout = html_div([
            dcc_input(id = "in1", value = "a"),
            dcc_input(id = "in2", value = "b"),
            html_div(id = "o-cache"),
            html_div(id = "o-cacheby"),
            html_div(id = "o-ignore"),
            html_div(id = "o-mgr")
        ])

        # 1. cache = true
        callback!(
            app, Output("o-cache", "children"), Input("in1", "value");
            background = true, cache = true, interval = 20
        ) do v
            n = Threads.atomic_add!(c_true_runs, 1) + 1
            return "val:$v:run$n"
        end

        # 2. cache_by = [() -> epoch[]]
        callback!(
            app, Output("o-cacheby", "children"), Input("in1", "value");
            background = true, cache_by = [() -> epoch[]], interval = 20
        ) do v
            n = Threads.atomic_add!(c_by_runs, 1) + 1
            return "ep$(epoch[]):$v:run$n"
        end

        # 3. cache_args_to_ignore = [2]
        callback!(
            app, Output("o-ignore", "children"), Input("in1", "value"), Input("in2", "value");
            background = true, cache = true, cache_args_to_ignore = [2], interval = 20
        ) do v1, v2
            n = Threads.atomic_add!(c_ign_runs, 1) + 1
            return "$v1/$v2/run$n"
        end

        # 4. Manager-level cache_by via per-callback manager
        custom_mgr = Dash.TaskBackgroundCallbackManager(cache_by = [() -> "static-key"])
        callback!(
            app, Output("o-mgr", "children"), Input("in1", "value");
            background = true, manager = custom_mgr, interval = 20
        ) do v
            n = Threads.atomic_add!(c_mgr_runs, 1) + 1
            return "mgr:$v:run$n"
        end

        # Also test app-level set_background_manager!
        app_mgr = Dash.TaskBackgroundCallbackManager()
        Dash.set_background_manager!(app, app_mgr)
        @test Dash.get_background_manager(app) === app_mgr

        _with_live_server(app) do base_url
            # 1. cache = true
            p1 = (
                output = "o-cache.children",
                outputs = (id = "o-cache", property = "children"),
                changedPropIds = ["in1.value"],
                inputs = [(id = "in1", property = "value", value = "hello")]
            )
            a1 = JSON3.read(String(_http_post_cb(base_url, p1).body))
            d1 = _poll_until_done(base_url, p1, String(a1.cacheKey), String(a1.job))
            @test d1.body.response[Symbol("o-cache")].children == "val:hello:run1"
            @test c_true_runs[] == 1

            # Second call with same input -> cache hit (runs stays 1!)
            a2 = JSON3.read(String(_http_post_cb(base_url, p1).body))
            @test a2.cacheKey == a1.cacheKey
            d2 = _poll_until_done(base_url, p1, String(a2.cacheKey), String(a2.job))
            @test d2.body.response[Symbol("o-cache")].children == "val:hello:run1"
            @test c_true_runs[] == 1

            # Different input -> cache miss (runs becomes 2)
            p1b = (
                output = "o-cache.children",
                outputs = (id = "o-cache", property = "children"),
                changedPropIds = ["in1.value"],
                inputs = [(id = "in1", property = "value", value = "world")]
            )
            a3 = JSON3.read(String(_http_post_cb(base_url, p1b).body))
            @test a3.cacheKey != a1.cacheKey
            d3 = _poll_until_done(base_url, p1b, String(a3.cacheKey), String(a3.job))
            @test d3.body.response[Symbol("o-cache")].children == "val:world:run2"
            @test c_true_runs[] == 2

            # 2. cache_by invalidation when epoch changes
            p2 = (
                output = "o-cacheby.children",
                outputs = (id = "o-cacheby", property = "children"),
                changedPropIds = ["in1.value"],
                inputs = [(id = "in1", property = "value", value = "k")]
            )
            b1 = JSON3.read(String(_http_post_cb(base_url, p2).body))
            db1 = _poll_until_done(base_url, p2, String(b1.cacheKey), String(b1.job))
            @test db1.body.response[Symbol("o-cacheby")].children == "ep1:k:run1"
            @test c_by_runs[] == 1

            b2 = JSON3.read(String(_http_post_cb(base_url, p2).body))
            db2 = _poll_until_done(base_url, p2, String(b2.cacheKey), String(b2.job))
            @test db2.body.response[Symbol("o-cacheby")].children == "ep1:k:run1"
            @test c_by_runs[] == 1

            epoch[] = 2
            b3 = JSON3.read(String(_http_post_cb(base_url, p2).body))
            @test b3.cacheKey != b1.cacheKey
            db3 = _poll_until_done(base_url, p2, String(b3.cacheKey), String(b3.job))
            @test db3.body.response[Symbol("o-cacheby")].children == "ep2:k:run2"
            @test c_by_runs[] == 2

            # 3. cache_args_to_ignore = [2]
            p3a = (
                output = "o-ignore.children",
                outputs = (id = "o-ignore", property = "children"),
                changedPropIds = ["in1.value"],
                inputs = [
                    (id = "in1", property = "value", value = "same"),
                    (id = "in2", property = "value", value = "first-ignored")
                ]
            )
            p3b = (
                output = "o-ignore.children",
                outputs = (id = "o-ignore", property = "children"),
                changedPropIds = ["in2.value"],
                inputs = [
                    (id = "in1", property = "value", value = "same"),
                    (id = "in2", property = "value", value = "second-ignored")
                ]
            )
            ig1 = JSON3.read(String(_http_post_cb(base_url, p3a).body))
            dig1 = _poll_until_done(base_url, p3a, String(ig1.cacheKey), String(ig1.job))
            @test dig1.body.response[Symbol("o-ignore")].children == "same/first-ignored/run1"

            ig2 = JSON3.read(String(_http_post_cb(base_url, p3b).body))
            @test ig2.cacheKey == ig1.cacheKey
            dig2 = _poll_until_done(base_url, p3b, String(ig2.cacheKey), String(ig2.job))
            @test dig2.body.response[Symbol("o-ignore")].children == "same/first-ignored/run1"
            @test c_ign_runs[] == 1

            # 4. Manager-level cache_by
            p4 = (
                output = "o-mgr.children",
                outputs = (id = "o-mgr", property = "children"),
                changedPropIds = ["in1.value"],
                inputs = [(id = "in1", property = "value", value = "m")]
            )
            m1 = JSON3.read(String(_http_post_cb(base_url, p4).body))
            dm1 = _poll_until_done(base_url, p4, String(m1.cacheKey), String(m1.job))
            @test dm1.body.response[Symbol("o-mgr")].children == "mgr:m:run1"

            m2 = JSON3.read(String(_http_post_cb(base_url, p4).body))
            dm2 = _poll_until_done(base_url, p4, String(m2.cacheKey), String(m2.job))
            @test dm2.body.response[Symbol("o-mgr")].children == "mgr:m:run1"
            @test c_mgr_runs[] == 1
        end
    end

    @testset "Custom AbstractBackgroundCallbackManager, expire TTL, cache_ignore_triggered, allow_duplicate" begin
        # Minimal custom manager proving the abstract manager interface is self-contained
        mutable struct _MockWorkerManager <: Dash.AbstractBackgroundCallbackManager
            results::Dict{String, Any}
            started::Int
            terminated::Vector{String}
            _MockWorkerManager() = new(Dict{String, Any}(), 0, String[])
        end
        function Dash.start_job!(m::_MockWorkerManager, cache_key::AbstractString, func, args, ctx, spec::Dash.BackgroundSpec)
            m.started += 1
            job_id = "mock-job-$(m.started)"
            m.results[job_id] = Dash.with_callback_context(ctx) do
                func(args...)
            end
            return job_id
        end
        function Dash.terminate_job!(m::_MockWorkerManager, job_id::AbstractString)
            push!(m.terminated, String(job_id))
            delete!(m.results, String(job_id))
            return true
        end
        Dash.job_running(::_MockWorkerManager, ::AbstractString) = false
        Dash.get_progress!(::_MockWorkerManager, ::AbstractString, ::AbstractString) = nothing
        Dash.get_updated_props!(::_MockWorkerManager, ::AbstractString, ::AbstractString) = Dict{String, Dict{String, Any}}()
        Dash.result_ready(m::_MockWorkerManager, ::AbstractString, job_id::AbstractString) = haskey(m.results, String(job_id))
        Dash.get_result!(m::_MockWorkerManager, ::AbstractString, job_id::AbstractString) = get(m.results, String(job_id), Dash.BACKGROUND_UNDEFINED)
        Dash.cleanup_job!(m::_MockWorkerManager, job_id::AbstractString) = (delete!(m.results, String(job_id)); nothing)

        mock_mgr = _MockWorkerManager()
        ttl_mgr = Dash.TaskBackgroundCallbackManager(cache_by = [() -> "ttl"], expire = 0.15)
        ttl_runs = Threads.Atomic{Int}(0)
        trig_runs = Threads.Atomic{Int}(0)

        app = dash()
        app.layout = html_div([
            dcc_input(id = "in1", value = "a"),
            dcc_input(id = "in2", value = "b"),
            html_div(id = "o-custom"),
            html_div(id = "o-ttl"),
            html_div(id = "o-trig"),
            html_div(id = "o-dup")
        ])

        callback!(
            app, Output("o-custom", "children"), Input("in1", "value");
            background = true, manager = mock_mgr, interval = 20
        ) do v
            return "custom:$v"
        end

        callback!(
            app, Output("o-ttl", "children"), Input("in1", "value");
            background = true, manager = ttl_mgr, interval = 20
        ) do v
            n = Threads.atomic_add!(ttl_runs, 1) + 1
            return "ttl:$v:$n"
        end

        callback!(
            app, Output("o-trig", "children"), Input("in1", "value"), Input("in2", "value");
            background = true, cache = true, cache_ignore_triggered = false, interval = 20
        ) do v1, v2
            n = Threads.atomic_add!(trig_runs, 1) + 1
            return "$(callback_context().triggered_id):$v1:$v2:$n"
        end

        callback!(
            app, Output("o-dup", "children"), Input("in1", "value")
        ) do v
            return "sync:$v"
        end
        callback!(
            app, Output("o-dup", "children"; allow_duplicate = true), Input("in2", "value");
            prevent_initial_call = true, background = true, interval = 20
        ) do v
            return "bg-dup:$v"
        end

        _with_live_server(app) do base_url
            # 1. Custom manager
            pc = (
                output = "o-custom.children",
                outputs = (id = "o-custom", property = "children"),
                changedPropIds = ["in1.value"],
                inputs = [(id = "in1", property = "value", value = "ok")]
            )
            rc0 = JSON3.read(String(_http_post_cb(base_url, pc).body))
            @test rc0.job == "mock-job-1"
            dc = _poll_until_done(base_url, pc, String(rc0.cacheKey), String(rc0.job))
            @test dc.resp.status == 200
            @test dc.body.response[Symbol("o-custom")].children == "custom:ok"
            @test mock_mgr.started == 1

            # 2. TTL expiration
            pt = (
                output = "o-ttl.children",
                outputs = (id = "o-ttl", property = "children"),
                changedPropIds = ["in1.value"],
                inputs = [(id = "in1", property = "value", value = "x")]
            )
            rt1 = JSON3.read(String(_http_post_cb(base_url, pt).body))
            dt1 = _poll_until_done(base_url, pt, String(rt1.cacheKey), String(rt1.job))
            @test dt1.body.response[Symbol("o-ttl")].children == "ttl:x:1"

            # Immediate hit before expiry
            rt2 = JSON3.read(String(_http_post_cb(base_url, pt).body))
            dt2 = _poll_until_done(base_url, pt, String(rt2.cacheKey), String(rt2.job))
            @test dt2.body.response[Symbol("o-ttl")].children == "ttl:x:1"
            @test ttl_runs[] == 1

            # Wait past TTL -> recomputes
            sleep(0.2)
            rt3 = JSON3.read(String(_http_post_cb(base_url, pt).body))
            dt3 = _poll_until_done(base_url, pt, String(rt3.cacheKey), String(rt3.job))
            @test dt3.body.response[Symbol("o-ttl")].children == "ttl:x:2"
            @test ttl_runs[] == 2

            # 3. cache_ignore_triggered = false distinguishes triggered input
            ptr1 = (
                output = "o-trig.children",
                outputs = (id = "o-trig", property = "children"),
                changedPropIds = ["in1.value"],
                inputs = [(id = "in1", property = "value", value = "a"), (id = "in2", property = "value", value = "b")]
            )
            ptr2 = (
                output = "o-trig.children",
                outputs = (id = "o-trig", property = "children"),
                changedPropIds = ["in2.value"],
                inputs = [(id = "in1", property = "value", value = "a"), (id = "in2", property = "value", value = "b")]
            )
            rg1 = JSON3.read(String(_http_post_cb(base_url, ptr1).body))
            dg1 = _poll_until_done(base_url, ptr1, String(rg1.cacheKey), String(rg1.job))
            @test dg1.body.response[Symbol("o-trig")].children == "in1:a:b:1"

            rg2 = JSON3.read(String(_http_post_cb(base_url, ptr2).body))
            @test rg2.cacheKey != rg1.cacheKey
            dg2 = _poll_until_done(base_url, ptr2, String(rg2.cacheKey), String(rg2.job))
            @test dg2.body.response[Symbol("o-trig")].children == "in2:a:b:2"
            @test trig_runs[] == 2

            # 4. allow_duplicate = true with background = true
            dup_hash = bytes2hex(SHA.sha256("in2.value"))
            pdup = (
                output = "o-dup.children@$(dup_hash)",
                outputs = (id = "o-dup", property = "children@$(dup_hash)"),
                changedPropIds = ["in2.value"],
                inputs = [(id = "in2", property = "value", value = "hello")]
            )
            rdup = JSON3.read(String(_http_post_cb(base_url, pdup).body))
            ddup = _poll_until_done(base_url, pdup, String(rdup.cacheKey), String(rdup.job))
            @test ddup.resp.status == 200
            @test ddup.body.response[Symbol("o-dup")].children == "bg-dup:hello"
        end
    end

    @testset "Concurrency check (feature 3.11) & per-request callback_context isolation" begin
        # sleep-based checks hold on one thread; CPU-bound overlap needs `julia -t 2`.
        Threads.nthreads() < 2 && @info "Concurrency checks running on one thread"

        bg10_started = Base.Event()
        app = dash()
        app.layout = html_div([
            html_button("Long10", id = "long10-btn"),
            html_button("Cancel10", id = "cancel10-btn"),
            dcc_input(id = "slow-in", value = "s"),
            dcc_input(id = "fast-in", value = "f"),
            dcc_input(id = "ctx-in", value = "c"),
            dcc_input(id = "bgctx-in", value = "bc"),
            html_div(id = "out-long10"),
            html_div(id = "out-slow"),
            html_div(id = "out-fast"),
            html_div(id = "out-ctx"),
            html_div(id = "out-bgctx")
        ])

        # 10-second background callback
        callback!(
            app, Output("out-long10", "children"), Input("long10-btn", "n_clicks");
            background = true,
            interval = 200,
            cancel = Input("cancel10-btn", "n_clicks")
        ) do n
            notify(bg10_started)
            sleep(10)
            return "long10:$n"
        end

        # Plain 2-second callback
        callback!(app, Output("out-slow", "children"), Input("slow-in", "value")) do v
            sleep(2)
            return "slow:$v"
        end

        # Fast normal callback
        callback!(app, Output("out-fast", "children"), Input("fast-in", "value")) do v
            return "fast:$v"
        end

        # Overlapping normal callback checking callback_context isolation
        callback!(app, Output("out-ctx", "children"), Input("ctx-in", "value")) do v
            ctx = callback_context()
            hdr = get(ctx.headers, "X-Req-Id", "")
            tag = get(ctx.args, "tag", "")
            tid = ctx.triggered_id
            sleep(0.15)
            # Re-read callback_context() AFTER sleep to ensure no cross-request leakage
            ctx2 = callback_context()
            return "$(v)|$(hdr)|$(tag)|$(tid)|$(get(ctx2.headers, "X-Req-Id", ""))|$(ctx2.inputs["ctx-in.value"])"
        end

        # Overlapping background callback checking callback_context isolation
        callback!(
            app, Output("out-bgctx", "children"), Input("bgctx-in", "value");
            background = true, interval = 30
        ) do v
            ctx = callback_context()
            hdr = get(ctx.headers, "X-Bg-Id", "")
            sleep(0.15)
            ctx2 = callback_context()
            return "$(v)|$(hdr)|$(ctx2.triggered_id)|$(get(ctx2.headers, "X-Bg-Id", ""))"
        end

        _with_live_server(app) do base_url
            # Warm up fast endpoint so JIT compilation doesn't affect timing checks
            fast_payload = (
                output = "out-fast.children",
                outputs = (id = "out-fast", property = "children"),
                changedPropIds = ["fast-in.value"],
                inputs = [(id = "fast-in", property = "value", value = "warmup")]
            )
            r_warm = _http_post_cb(base_url, fast_payload)
            @test r_warm.status == 200

            # 1. 10-second background callback must NOT delay a fast normal callback (< 1s)
            p_long10 = (
                output = "out-long10.children",
                outputs = (id = "out-long10", property = "children"),
                changedPropIds = ["long10-btn.n_clicks"],
                inputs = [(id = "long10-btn", property = "n_clicks", value = 1)]
            )
            t_start_bg = time()
            r_bg10 = _http_post_cb(base_url, p_long10)
            dt_start_bg = time() - t_start_bg
            @test r_bg10.status == 200
            @test dt_start_bg < 1.0
            b_bg10 = JSON3.read(String(r_bg10.body))
            wait(bg10_started)

            t_fast1 = time()
            r_fast1 = _http_post_cb(base_url, (
                output = "out-fast.children",
                outputs = (id = "out-fast", property = "children"),
                changedPropIds = ["fast-in.value"],
                inputs = [(id = "fast-in", property = "value", value = "during-bg10")]
            ))
            dt_fast1 = time() - t_fast1
            @test r_fast1.status == 200
            @test JSON3.read(String(r_fast1.body)).response[Symbol("out-fast")].children == "fast:during-bg10"
            @test dt_fast1 < 1.0

            # Cancel the 10-second background job so the test doesn't wait 10s
            p_cancel10 = (
                output = "cancel10-btn.id",
                outputs = (id = "cancel10-btn", property = "id"),
                changedPropIds = ["cancel10-btn.n_clicks"],
                inputs = [(id = "cancel10-btn", property = "n_clicks", value = 1)]
            )
            @test _http_post_cb(base_url, p_cancel10; query = "cancelJob=$(b_bg10.job)").status == 204
            @test _http_post_cb(base_url, _poll_payload(p_long10); query = "cacheKey=$(b_bg10.cacheKey)&job=$(b_bg10.job)").status == 204

            # 2. Plain sleep(2) callback must NOT delay a fast normal callback (< 1s)
            p_slow = (
                output = "out-slow.children",
                outputs = (id = "out-slow", property = "children"),
                changedPropIds = ["slow-in.value"],
                inputs = [(id = "slow-in", property = "value", value = "zzz")]
            )
            t_slow_start = time()
            slow_task = Threads.@spawn _http_post_cb(base_url, p_slow)
            sleep(0.1) # Ensure slow request is already inside sleep(2)

            t_fast2 = time()
            r_fast2 = _http_post_cb(base_url, (
                output = "out-fast.children",
                outputs = (id = "out-fast", property = "children"),
                changedPropIds = ["fast-in.value"],
                inputs = [(id = "fast-in", property = "value", value = "during-sleep2")]
            ))
            dt_fast2 = time() - t_fast2
            @test r_fast2.status == 200
            @test JSON3.read(String(r_fast2.body)).response[Symbol("out-fast")].children == "fast:during-sleep2"
            @test dt_fast2 < 1.0

            r_slow = fetch(slow_task)
            dt_slow = time() - t_slow_start
            @test r_slow.status == 200
            @test JSON3.read(String(r_slow.body)).response[Symbol("out-slow")].children == "slow:zzz"
            @test dt_slow >= 1.8

            # 3. Per-request callback_context() isolation across 6 overlapping normal requests
            ctx_tasks = [
                Threads.@spawn begin
                    r = _http_post_cb(
                        base_url,
                        (
                            output = "out-ctx.children",
                            outputs = (id = "out-ctx", property = "children"),
                            changedPropIds = ["ctx-in.value"],
                            inputs = [(id = "ctx-in", property = "value", value = "val-$i")]
                        );
                        query = "tag=t$i",
                        headers = ["X-Req-Id" => "req-$i"]
                    )
                    (i = i, status = r.status, val = JSON3.read(String(r.body)).response[Symbol("out-ctx")].children)
                end for i in 1:6
            ]
            for t in ctx_tasks
                res = fetch(t)
                @test res.status == 200
                @test res.val == "val-$(res.i)|req-$(res.i)|t$(res.i)|ctx-in|req-$(res.i)|val-$(res.i)"
            end

            # 4. Per-job callback_context() isolation across 4 overlapping background jobs
            bg_tasks = [
                Threads.@spawn begin
                    p = (
                        output = "out-bgctx.children",
                        outputs = (id = "out-bgctx", property = "children"),
                        changedPropIds = ["bgctx-in.value"],
                        inputs = [(id = "bgctx-in", property = "value", value = "bg-$i")]
                    )
                    init = JSON3.read(String(_http_post_cb(base_url, p; headers = ["X-Bg-Id" => "hdr-$i"]).body))
                    done = _poll_until_done(base_url, p, String(init.cacheKey), String(init.job))
                    (i = i, status = done.resp.status, val = done.body.response[Symbol("out-bgctx")].children)
                end for i in 1:4
            ]
            for t in bg_tasks
                res = fetch(t)
                @test res.status == 200
                @test res.val == "bg-$(res.i)|hdr-$(res.i)|bgctx-in|hdr-$(res.i)"
            end
        end
    end

    @testset "Memory: cancelled and abandoned jobs, bounded cache" begin
        finish = Base.Event()
        manager = TaskBackgroundCallbackManager(job_ttl = 0.3, cache_maxsize = 2)
        app = dash(background_callback_manager = manager)
        app.layout = html_div([dcc_input(id = "in", value = ""), html_div(id = "out"), html_div(id = "cached")])
        callback!(app, Output("out", "children"), Input("in", "value"); background = true) do v
            v == "wait" && wait(finish)
            return "done:$v"
        end
        cached_runs = Threads.Atomic{Int}(0)
        callback!(app, Output("cached", "children"), Input("in", "value"); background = true, cache = true) do v
            return "$v:$(Threads.atomic_add!(cached_runs, 1) + 1)"
        end
        handler = make_handler(app)
        payload(out, v) = (
            output = "$out.children", outputs = (id = out, property = "children"),
            changedPropIds = ["in.value"], inputs = [(id = "in", property = "value", value = v)],
        )
        post(out, v; query = "") = Dash.HttpHelpers.handle(handler, HTTP.Request(
            "POST", "/_dash-update-component" * query, ["Content-Type" => "application/json"], JSON3.write(payload(out, v))))
        start(out, v; kw...) = JSON3.read(String(post(out, v; kw...).body))
        poll(out, job) = post(out, nothing; query = "?cacheKey=$(job.cacheKey)&job=$(job.job)")
        is_finished(job) = !manager.jobs[String(job.job)].running
        app_jobs() = Dash._get_app_background_state(app).job_managers
        function run_cached(v)
            job = start("cached", v)
            @test timedwait(() -> is_finished(job), 10; pollint = 0.01) === :ok
            return JSON3.read(String(poll("cached", job).body)).response.cached.children
        end

        # A cancelled job is forgotten at once, also while its task is still running.
        waiting = start("out", "wait")
        start("out", "other"; query = "?cancelJob=$(waiting.job)")
        @test !haskey(manager.jobs, String(waiting.job))
        @test !haskey(app_jobs(), String(waiting.job))
        @test poll("out", waiting).status == 204
        notify(finish)

        # A finished job nobody collects is kept for `job_ttl`, then dropped by the next start.
        abandoned = start("out", "abandoned")
        polled = start("out", "polled")
        @test timedwait(() -> is_finished(abandoned) && is_finished(polled), 10; pollint = 0.01) === :ok
        start("out", "x")
        @test haskey(manager.jobs, String(abandoned.job))
        sleep(0.4)
        Dash.get_result!(manager, String(polled.cacheKey), String(polled.job)) # still being polled
        start("out", "y")
        @test !haskey(manager.jobs, String(abandoned.job))
        @test !haskey(app_jobs(), String(abandoned.job))
        @test JSON3.read(String(poll("out", polled).body)).response.out.children == "done:polled"

        # The cache drops the least recently used result.
        @test run_cached("a") == "a:1"
        @test run_cached("b") == "b:2"
        @test run_cached("a") == "a:1"
        @test run_cached("c") == "c:3"
        @test length(manager.cache) == 2
        @test run_cached("a") == "a:1"
        @test run_cached("b") == "b:4"

        # `nothing` removes the limits.
        unlimited = TaskBackgroundCallbackManager(job_ttl = nothing, cache_maxsize = nothing)
        foreach(i -> Dash._store_cached!(unlimited, string(i), i), 1:200)
        @test length(unlimited.cache) == 200
        @test_throws ErrorException TaskBackgroundCallbackManager(cache_maxsize = 0)
        @test_throws ErrorException TaskBackgroundCallbackManager(job_ttl = -1)
    end

end
