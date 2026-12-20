# Start the app from the fork root: julia --project=examples/DashApp examples/DashApp/run.jl
# Environment variables: HOST (127.0.0.1), PORT (8050), DASH_DEBUG (true),
# DASHAPP_PLOTLYJS (unset | vendor | https://... URL of a plotly.js bundle).
using DashApp
DashApp.main()
