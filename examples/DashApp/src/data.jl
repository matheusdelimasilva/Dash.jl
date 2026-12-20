# Deterministic, synthetic sample data. Nothing is downloaded, so the app runs
# offline and the tests are reproducible. Each function uses its own seeded RNG.

"Seeded RNG so every dataset is the same on every run."
rng(seed) = MersenneTwister(seed)

"Iris-like dataset: three species, four measurements."
function iris_df()
    r = rng(1)
    species = ["setosa", "versicolor", "virginica"]
    centers = Dict(
        "setosa" => (5.0, 3.4, 1.5, 0.25),
        "versicolor" => (5.9, 2.8, 4.3, 1.3),
        "virginica" => (6.6, 3.0, 5.6, 2.0),
    )
    rows = NamedTuple[]
    for s in species, _ in 1:50
        c = centers[s]
        push!(rows, (
            sepal_length = round(c[1] + 0.35randn(r); digits = 2),
            sepal_width = round(c[2] + 0.3randn(r); digits = 2),
            petal_length = round(c[3] + 0.4randn(r); digits = 2),
            petal_width = round(max(0.1, c[4] + 0.2randn(r)); digits = 2),
            species = s,
        ))
    end
    return DataFrame(rows)
end

"Gapminder-like panel: country, continent, year, life expectancy, GDP, population."
function gapminder_df()
    r = rng(2)
    countries = [
        ("Brazil", "BRA", "Americas"), ("United States", "USA", "Americas"),
        ("Canada", "CAN", "Americas"), ("Mexico", "MEX", "Americas"),
        ("Argentina", "ARG", "Americas"), ("Germany", "DEU", "Europe"),
        ("France", "FRA", "Europe"), ("Italy", "ITA", "Europe"),
        ("Spain", "ESP", "Europe"), ("Norway", "NOR", "Europe"),
        ("Japan", "JPN", "Asia"), ("China", "CHN", "Asia"),
        ("India", "IND", "Asia"), ("Indonesia", "IDN", "Asia"),
        ("Nigeria", "NGA", "Africa"), ("Egypt", "EGY", "Africa"),
        ("Kenya", "KEN", "Africa"), ("South Africa", "ZAF", "Africa"),
        ("Australia", "AUS", "Oceania"), ("New Zealand", "NZL", "Oceania"),
    ]
    years = 1952:5:2007
    rows = NamedTuple[]
    for (name, iso, continent) in countries
        base_life = 40 + 25rand(r)
        base_gdp = 500 + 8000rand(r)
        base_pop = 5e6 + 2e8rand(r)
        for (i, y) in enumerate(years)
            push!(rows, (
                country = name, iso_alpha = iso, continent = continent, year = y,
                lifeExp = round(min(83.0, base_life + 2.2i + randn(r)); digits = 1),
                gdpPercap = round(base_gdp * 1.035^(5i) * (1 + 0.05randn(r)); digits = 1),
                pop = round(Int, base_pop * 1.015^(5i)),
            ))
        end
    end
    return DataFrame(rows)
end

"Daily OHLC series for finance traces."
function stock_df(; n = 120)
    r = rng(3)
    dates = Date(2024, 1, 1) .+ Day.(0:n-1)
    close = cumsum(randn(r, n)) .+ 100
    open = close .+ 0.8randn(r, n)
    high = max.(open, close) .+ abs.(randn(r, n))
    low = min.(open, close) .- abs.(randn(r, n))
    volume = rand(r, 1_000:10_000, n)
    return DataFrame(date = dates, open = open, high = high, low = low, close = close, volume = volume)
end

"Hourly time series with three named signals."
function timeseries_df(; n = 24 * 14)
    r = rng(4)
    t = DateTime(2024, 6, 1) .+ Hour.(0:n-1)
    x = collect(1:n)
    return DataFrame(
        time = t,
        temperature = 20 .+ 5sin.(2π .* x ./ 24) .+ 0.6randn(r, n),
        humidity = 60 .+ 10cos.(2π .* x ./ 24) .+ 2randn(r, n),
        pressure = 1013 .+ cumsum(0.1randn(r, n)),
    )
end

"A small sales table used by the DataTable page."
function sales_df()
    r = rng(5)
    regions = ["North", "South", "East", "West"]
    products = ["Widget", "Gadget", "Doohickey", "Gizmo", "Thingamajig"]
    rows = NamedTuple[]
    id = 1
    for region in regions, product in products
        units = rand(r, 10:500)
        price = round(5 + 95rand(r); digits = 2)
        push!(rows, (
            id = id, region = region, product = product, units = units,
            price = price, revenue = round(units * price; digits = 2),
            growth = round(-0.3 + 0.8rand(r); digits = 3),
            in_stock = rand(r) > 0.3,
            launched = string(Date(2020, 1, 1) + Day(rand(r, 0:1500))),
        ))
        id += 1
    end
    return DataFrame(rows)
end

"Convert a DataFrame to the `data` format DashTable expects (vector of row dicts)."
df_to_records(df::DataFrame) = [Dict(String(k) => v for (k, v) in pairs(row)) for row in eachrow(df)]

"Matlab-style `peaks` surface on an n×n grid."
function peaks(n = 50)
    xs = range(-3, 3; length = n)
    ys = range(-3, 3; length = n)
    z = [3(1 - x)^2 * exp(-x^2 - (y + 1)^2) - 10(x / 5 - x^3 - y^5) * exp(-x^2 - y^2) - exp(-(x + 1)^2 - y^2) / 3
         for y in ys, x in xs]
    return collect(xs), collect(ys), z
end

"Sankey links: energy flow example."
const SANKEY = (
    labels = ["Coal", "Gas", "Solar", "Wind", "Electricity", "Heat", "Homes", "Industry", "Losses"],
    source = [0, 1, 1, 2, 3, 4, 4, 4, 5, 5],
    target = [4, 4, 5, 4, 4, 6, 7, 8, 6, 7],
    value = [30, 20, 10, 15, 12, 35, 30, 12, 6, 4],
)

"Hierarchy for treemap / sunburst / icicle."
const HIERARCHY = (
    ids = ["Earth", "Americas", "Europe", "Asia", "Brazil", "USA", "Germany", "France", "Japan", "India"],
    labels = ["Earth", "Americas", "Europe", "Asia", "Brazil", "USA", "Germany", "France", "Japan", "India"],
    parents = ["", "Earth", "Earth", "Earth", "Americas", "Americas", "Europe", "Europe", "Asia", "Asia"],
    values = [0, 0, 0, 0, 215, 335, 83, 68, 125, 1400],
)

"US state codes with a synthetic metric, for `locationmode = \"USA-states\"`."
function us_states_df()
    r = rng(6)
    codes = ["AL", "AK", "AZ", "AR", "CA", "CO", "CT", "DE", "FL", "GA", "HI", "ID", "IL", "IN", "IA",
             "KS", "KY", "LA", "ME", "MD", "MA", "MI", "MN", "MS", "MO", "MT", "NE", "NV", "NH", "NJ",
             "NM", "NY", "NC", "ND", "OH", "OK", "OR", "PA", "RI", "SC", "SD", "TN", "TX", "UT", "VT",
             "VA", "WA", "WV", "WI", "WY"]
    return DataFrame(state = codes, value = round.(100 .* rand(r, length(codes)); digits = 1))
end

"Cities with coordinates for scattergeo / map traces."
const CITIES = DataFrame(
    city = ["São Paulo", "New York", "London", "Tokyo", "Sydney", "Cairo", "Moscow", "Mumbai", "Mexico City", "Lagos"],
    lat = [-23.55, 40.71, 51.51, 35.68, -33.87, 30.04, 55.76, 19.08, 19.43, 6.52],
    lon = [-46.63, -74.01, -0.13, 139.69, 151.21, 31.24, 37.62, 72.88, -99.13, 3.38],
    pop_m = [22.4, 18.8, 9.5, 37.4, 5.4, 21.3, 12.6, 20.7, 21.8, 15.4],
)
