using Test
using Dash
using Dash: HTTP, JSON3, make_handler, HttpHelpers, DevTools

function _get_html(handler, path = "/", headers = Pair{String, String}[])
    resp = HttpHelpers.handle(handler, HTTP.Request("GET", path, headers))
    @test resp.status == 200
    return String(copy(resp.body))
end

@testset "Social meta tags (non-Pages apps)" begin
    @testset "Default app without description or image omits social meta" begin
        app = dash()
        app.layout = html_div("hello")
        html = _get_html(make_handler(app))

        @test occursin("<meta http-equiv=\"X-UA-Compatible\" content=\"IE=edge\">", html)
        @test occursin("<meta charset=\"UTF-8\">", html)
        @test occursin("<meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">", html)
        @test !occursin("og:title", html)
        @test !occursin("og:description", html)
        @test !occursin("og:image", html)
        @test !occursin("twitter:card", html)
    end

    @testset "Non-Pages app with title, description, and asset image emits social meta" begin
        app = dash(
            title = "Sales Dashboard",
            description = "Quarterly revenue & KPIs",
            image = "hero.png",
        )
        app.layout = html_div("sales")
        html = _get_html(make_handler(app))

        @test occursin("<meta name=\"description\" content=\"Quarterly revenue &amp; KPIs\">", html)
        @test occursin("<meta property=\"twitter:card\" content=\"summary_large_image\">", html)
        @test occursin("<meta property=\"twitter:url\" content=\"/\">", html)
        @test occursin("<meta property=\"twitter:title\" content=\"Sales Dashboard\">", html)
        @test occursin("<meta property=\"twitter:description\" content=\"Quarterly revenue &amp; KPIs\">", html)
        @test occursin("<meta property=\"twitter:image\" content=\"/assets/hero.png\">", html)
        @test occursin("<meta property=\"og:title\" content=\"Sales Dashboard\">", html)
        @test occursin("<meta property=\"og:type\" content=\"website\">", html)
        @test occursin("<meta property=\"og:description\" content=\"Quarterly revenue &amp; KPIs\">", html)
        @test occursin("<meta property=\"og:image\" content=\"/assets/hero.png\">", html)
    end

    @testset "External image URL, custom prefix, and HTML escaping" begin
        app = dash(
            title = "App <1> & \"2\"",
            description = "Desc <script>x</script>",
            image = "https://cdn.example.com/card.png",
            url_base_pathname = "/analytics/",
        )
        app.layout = html_div("ok")
        html = _get_html(make_handler(app), "/analytics/")

        @test occursin("<meta property=\"og:title\" content=\"App &lt;1&gt; &amp; &quot;2&quot;\">", html)
        @test occursin("<meta property=\"og:description\" content=\"Desc &lt;script&gt;x&lt;/script&gt;\">", html)
        @test occursin("<meta property=\"og:image\" content=\"https://cdn.example.com/card.png\">", html)
        @test occursin("<meta property=\"twitter:image\" content=\"https://cdn.example.com/card.png\">", html)
        @test occursin("<meta property=\"twitter:url\" content=\"/analytics/\">", html)
    end

    @testset "Image-only app (empty description) emits social meta" begin
        app = dash(title = "Visual App", image = "preview.png")
        app.layout = html_div("ok")
        html = _get_html(make_handler(app))

        @test occursin("<meta property=\"og:title\" content=\"Visual App\">", html)
        @test occursin("<meta property=\"og:image\" content=\"/assets/preview.png\">", html)
        @test occursin("<meta property=\"og:description\" content=\"\">", html)
    end

    @testset "include_pages_meta = false suppresses social meta" begin
        app = dash(
            title = "Quiet App",
            description = "Hidden meta",
            image = "hero.png",
            include_pages_meta = false,
        )
        app.layout = html_div("ok")
        html = _get_html(make_handler(app))

        @test !occursin("og:title", html)
        @test !occursin("twitter:card", html)
    end

    @testset "Custom viewport meta tag is not duplicated" begin
        app = dash(
            meta_tags = [Dict("name" => "viewport", "content" => "width=1024")],
        )
        app.layout = html_div("ok")
        html = _get_html(make_handler(app))

        @test count("name=\"viewport\"", html) == 1
        @test occursin("width=1024", html)
    end

    @testset "Pages app does not duplicate social meta tags" begin
        app = dash(
            use_pages = true,
            title = "Site",
            description = "Site desc",
            image = "https://cdn.example.com/site.png",
        )
        register_page!(
            app,
            "/";
            layout = html_div("Home"),
            title = "Home Page",
            description = "Home desc",
        )
        html = _get_html(make_handler(app), "/", ["Host" => "example.test"])

        @test count("<meta property=\"og:title\"", html) == 1
        @test count("<meta property=\"twitter:card\"", html) == 1
        @test occursin("<meta property=\"og:title\" content=\"Home Page\">", html)
        @test occursin("<meta property=\"og:description\" content=\"Home desc\">", html)
        @test occursin("<meta property=\"twitter:url\" content=\"http://example.test/\">", html)
    end
end

@testset "DevTools disable_version_check" begin
    withenv("DASH_DISABLE_VERSION_CHECK" => nothing) do
        @test DevTools().disable_version_check == false
        @test DevTools(true).disable_version_check == false
        @test DevTools(false; disable_version_check = true).disable_version_check == true
        @test DevTools(true; disable_version_check = true).disable_version_check == true
        @test DevTools(true; disable_version_check = false).disable_version_check == false
    end

    withenv("DASH_DISABLE_VERSION_CHECK" => "true") do
        @test DevTools().disable_version_check == true
        @test DevTools(true).disable_version_check == true
        @test DevTools(true; disable_version_check = false).disable_version_check == false
    end

    withenv("DASH_DISABLE_VERSION_CHECK" => "false") do
        @test DevTools().disable_version_check == false
        @test DevTools(false; disable_version_check = true).disable_version_check == true
    end
end
