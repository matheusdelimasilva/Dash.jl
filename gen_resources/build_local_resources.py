#!/usr/bin/env python3
"""Generate local DashNext.jl frontend resources from pinned vendor/dash and vendor/plotly.js trees.

Uses only the Python standard library. Emits JSON-formatted YAML files (valid YAML 1.2)
matching the existing Dash.jl artifact schema alongside dash_deps/ and dash_renderer_deps/.
"""

from __future__ import annotations

import argparse
import json
import re
import shutil
import sys
from pathlib import Path
from typing import Any

JULIA_RESERVED_WORDS = frozenset(
    {
        "baremodule",
        "begin",
        "break",
        "catch",
        "const",
        "continue",
        "do",
        "else",
        "elseif",
        "end",
        "export",
        "false",
        "finally",
        "for",
        "function",
        "global",
        "if",
        "import",
        "let",
        "local",
        "macro",
        "module",
        "quote",
        "return",
        "struct",
        "true",
        "try",
        "using",
        "while",
    }
)

DCC_ASYNC_RESOURCES = [
    "datepicker",
    "dropdown",
    "graph",
    "highlight",
    "markdown",
    "mathjax",
    "slider",
    "upload",
]

DASH_TABLE_ASYNC_RESOURCES = [
    "export",
    "table",
    "highlight",
]

COMPONENT_PACKAGES = [
    ("dash_core_components", "dcc", "dcc"),
    ("dash_html_components", "html", "html"),
    ("dash_table", "dash_table", "dash"),
]


def read_py_version(path: Path) -> str:
    text = path.read_text(encoding="utf-8")
    match = re.search(r'^__version__\s*=\s*["\']([^"\']+)["\']', text, re.MULTILINE)
    if not match:
        raise RuntimeError(f"Could not find __version__ in {path}")
    return match.group(1)


def read_json(path: Path) -> Any:
    return json.loads(path.read_text(encoding="utf-8"))


def write_yaml_json(path: Path, data: Any) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(
        json.dumps(data, indent=2, ensure_ascii=False) + "\n",
        encoding="utf-8",
    )


def copy_file(src: Path, dst: Path) -> None:
    if not src.is_file():
        raise FileNotFoundError(f"Required source file not found: {src}")
    dst.parent.mkdir(parents=True, exist_ok=True)
    shutil.copy2(src, dst)


def copy_optional_license(src_js: Path, dst_js: Path) -> None:
    lic = Path(f"{src_js}.LICENSE.txt")
    if lic.is_file():
        copy_file(lic, Path(f"{dst_js}.LICENSE.txt"))


def filter_prop(prop_name: str, prop: dict[str, Any]) -> bool:
    if prop_name in JULIA_RESERVED_WORDS or prop_name == "setProps":
        return False
    if "type" in prop:
        arg_type = prop["type"].get("name")
        if arg_type in {"func", "symbol", "instanceOf"}:
            return False
        if arg_type == "union":
            members = prop["type"].get("value") or []
            if members and all(
                isinstance(m, dict) and m.get("name") in {"func", "symbol", "instanceOf"}
                for m in members
            ):
                return False
        return True
    if "flowType" in prop:
        flow_type = prop["flowType"]
        if flow_type.get("name") == "signature":
            return flow_type.get("type") == "object"
        return True
    return False


def jl_type(type_object: dict[str, Any] | None) -> str:
    if not isinstance(type_object, dict):
        return ""
    name = type_object.get("name", "")
    if name == "array":
        return "Array"
    if name == "bool":
        return "Bool"
    if name == "number":
        return "Real"
    if name == "string":
        return "String"
    if name == "object":
        return "Dict"
    if name == "any":
        return "Bool | Real | String | Dict | Array"
    if name == "element":
        return "dash component"
    if name == "node":
        return "a list of or a singular dash component, string or number"
    if name == "literal":
        val = type_object.get("value")
        return "" if val is None else str(val)
    if name == "enum":
        values = type_object.get("value") or []
        if isinstance(values, list):
            return ", ".join(str(item.get("value", "")) for item in values if isinstance(item, dict))
        return str(values)
    if name == "union":
        values = type_object.get("value") or []
        parts = [jl_type(sub) for sub in values if isinstance(sub, dict)]
        return " | ".join(p for p in parts if p)
    if name == "arrayOf":
        sub = jl_type(type_object.get("value"))
        return f"Array of {sub}s" if sub else "Array"
    if name == "objectOf":
        sub = jl_type(type_object.get("value"))
        return f"Dict with Strings as keys and values of type {sub}" if sub else "Dict"
    if name in {"shape", "exact"}:
        fields = type_object.get("value")
        if not isinstance(fields, dict):
            return "Dict"
        child_names = ", ".join(fields.keys())
        nested = "".join(
            format_arg_docstring(
                child_name,
                child_prop,
                bool(child_prop.get("required", False)),
                str(child_prop.get("description", "")),
                1,
            )
            for child_name, child_prop in fields.items()
            if isinstance(child_prop, dict)
        )
        return f"lists containing elements {child_names}{nested}"
    return ""


def format_arg_docstring(
    prop_name: str,
    type_object: dict[str, Any] | None,
    required: bool,
    description: str,
    indent_num: int = 0,
) -> str:
    typename = jl_type(type_object)
    indent = "   " * indent_num
    req_str = "required" if required else "optional"
    if "\n" in typename:
        return (
            f"{indent}- `{prop_name}` ({req_str}):"
            f"{description}. {prop_name} has the following type: {typename}"
        )
    type_prefix = f"{typename}; " if typename else ""
    desc_suffix = f": {description}" if description else ""
    return f"{indent}- `{prop_name}` ({type_prefix}{req_str}){desc_suffix}"


def component_docstring(name: str, props: dict[str, dict[str, Any]], description: str) -> str:
    article = "An " if name and name[0].lower() in "aeiou" else "A "
    lines = [f"{article}{name} component\n{description}\n"]
    ordered_names: list[str] = []
    if "children" in props:
        ordered_names.append("children")
    if "id" in props:
        ordered_names.append("id")
    ordered_names.extend(sorted(k for k in props if k not in {"children", "id"}))
    for pname in ordered_names:
        prop = props[pname]
        type_obj = prop.get("type") if "type" in prop else prop.get("flowType")
        lines.append(
            format_arg_docstring(
                pname,
                type_obj,
                bool(prop.get("required", False)),
                str(prop.get("description", "")),
                0,
            )
        )
    return "\n".join(lines)


def build_components_yaml(dash_dir: Path, pkg_name: str, subdir: str, prefix: str) -> dict[str, Any]:
    pkg_dir = dash_dir / subdir
    pkg_info = read_json(pkg_dir / "package-info.json")
    metadata = read_json(pkg_dir / "metadata.json")

    components: list[dict[str, Any]] = []
    for file_key in sorted(metadata.keys(), key=lambda k: k.split("/")[-1].split(".")[0]):
        comp_meta = metadata[file_key]
        comp_name = file_key.split("/")[-1].split(".")[0]
        raw_props = comp_meta.get("props") or {}
        filtered = {k: v for k, v in raw_props.items() if filter_prop(k, v)}
        regular_args = sorted(k for k in filtered if not k.endswith("-*"))
        wild_args = sorted(k[:-2] for k in filtered if k.endswith("-*"))
        components.append(
            {
                "name": comp_name,
                "args": regular_args,
                "wild_args": wild_args,
                "docstr": component_docstring(
                    comp_name, filtered, str(comp_meta.get("description", ""))
                ),
            }
        )

    return {
        "version": pkg_info["version"],
        "name": pkg_name,
        "prefix": prefix,
        "components": components,
    }


def react_cdn_urls(pkg: str, version: str) -> dict[str, str]:
    if version.startswith("19."):
        base = f"https://unpkg.com/umd-react@{version}/dist/{pkg}"
    else:
        base = f"https://unpkg.com/{pkg}@{version}/umd/{pkg}"
    return {
        "prod": f"{base}.production.min.js",
        "dev": f"{base}.development.js",
    }


def build_renderer_bundle(
    dash_dir: Path, out_dir: Path, react_version: str
) -> dict[str, Any]:
    renderer_version = read_py_version(dash_dir / "_dash_renderer.py")
    react_urls = react_cdn_urls("react", react_version)
    reactdom_urls = react_cdn_urls("react-dom", react_version)
    shim_rel = "dash-renderer/build/react-shim.min.js"
    shim_url = f"https://unpkg.com/dash-renderer@{renderer_version}/build/react-shim.min.js"

    prod_deps = [
        {
            "relative_package_path": "deps/polyfill@7.12.1.min.js",
            "external_url": "https://unpkg.com/@babel/polyfill@7.12.1/dist/polyfill.min.js",
        },
        {
            "relative_package_path": f"deps/react@{react_version}.min.js",
            "external_url": react_urls["prod"],
        },
        {
            "relative_package_path": f"deps/react-dom@{react_version}.min.js",
            "external_url": reactdom_urls["prod"],
        },
        {
            "relative_package_path": shim_rel,
            "external_url": shim_url,
        },
        {
            "relative_package_path": "deps/prop-types@15.8.1.min.js",
            "external_url": "https://unpkg.com/prop-types@15.8.1/prop-types.min.js",
        },
    ]

    dev_deps = [
        {
            "relative_package_path": "deps/polyfill@7.12.1.min.js",
            "external_url": "https://unpkg.com/@babel/polyfill@7.12.1/dist/polyfill.min.js",
        },
        {
            "relative_package_path": f"deps/react@{react_version}.js",
            "external_url": react_urls["dev"],
        },
        {
            "relative_package_path": f"deps/react-dom@{react_version}.js",
            "external_url": reactdom_urls["dev"],
        },
        {
            "relative_package_path": shim_rel,
            "external_url": shim_url,
        },
        {
            "relative_package_path": "deps/prop-types@15.8.1.js",
            "external_url": "https://unpkg.com/prop-types@15.8.1/prop-types.js",
        },
    ]

    renderer_resources: list[dict[str, Any]] = [
        {
            "type": "js",
            "external_url": f"https://unpkg.com/dash-renderer@{renderer_version}/build/dash_renderer.min.js",
            "dev_package_path": "dash-renderer/build/dash_renderer.dev.js",
            "relative_package_path": "dash-renderer/build/dash_renderer.min.js",
        }
    ]

    if (dash_dir / "dash-renderer/build/dash_renderer.min.js.map").is_file():
        map_entry: dict[str, Any] = {
            "type": "js",
            "dynamic": True,
            "relative_package_path": "dash-renderer/build/dash_renderer.min.js.map",
        }
        if (dash_dir / "dash-renderer/build/dash_renderer.dev.js.map").is_file():
            map_entry["dev_package_path"] = "dash-renderer/build/dash_renderer.dev.js.map"
        renderer_resources.append(map_entry)

    for worker in ("dash-ws-worker.js", "dash-stream-worker.js"):
        rel = f"dash-renderer/build/{worker}"
        if (dash_dir / rel).is_file():
            renderer_resources.append(
                {
                    "type": "js",
                    "dynamic": True,
                    "relative_package_path": rel,
                }
            )

    deps_root = out_dir / "dash_renderer_deps"
    copied: set[str] = set()
    for entry in prod_deps + dev_deps + renderer_resources:
        for key in ("relative_package_path", "dev_package_path"):
            rel = entry.get(key)
            if rel and rel not in copied:
                src = dash_dir / rel
                dst = deps_root / rel
                copy_file(src, dst)
                copy_optional_license(src, dst)
                copied.add(rel)

    return {
        "version": renderer_version,
        "js_dist_dependencies": {
            "namespace": "dash",
            "prod": prod_deps,
            "dev": dev_deps,
        },
        "deps": [
            {
                "namespace": "dash",
                "resources": renderer_resources,
            }
        ],
    }


def build_dash_bundle(
    dash_dir: Path,
    plotly_js: Path,
    plotly_pkg_json: Path,
    out_dir: Path,
    build_number: int,
) -> dict[str, Any]:
    dash_version = read_py_version(dash_dir / "version.py")
    dcc_version = read_json(dash_dir / "dcc/package-info.json")["version"]
    html_version = read_json(dash_dir / "html/package-info.json")["version"]
    table_version = read_json(dash_dir / "dash_table/package-info.json")["version"]
    plotly_version = read_json(plotly_pkg_json)["version"]

    deps_root = out_dir / "dash_deps"
    resources: list[dict[str, Any]] = []

    # Eager Plotly.js MUST load before dcc so window.Plotly is defined before dcc.Graph mounts.
    plotly_rel = "dcc/plotly.min.js"
    copy_file(plotly_js, deps_root / plotly_rel)
    plotly_license = plotly_pkg_json.parent / "LICENSE"
    if plotly_license.is_file():
        copy_file(plotly_license, deps_root / f"{plotly_rel}.LICENSE.txt")
    resources.append(
        {
            "type": "js",
            "external_url": f"https://cdn.plot.ly/plotly-{plotly_version}.min.js",
            "relative_package_path": plotly_rel,
        }
    )

    def add_dash_file(
        rel: str,
        external_url: str,
        *,
        async_val: bool | str | None = None,
        dynamic: bool | None = None,
        optional: bool = False,
    ) -> None:
        src = dash_dir / rel
        if not src.is_file():
            if optional:
                return
            raise FileNotFoundError(f"Missing Dash frontend asset: {src}")
        dst = deps_root / rel
        copy_file(src, dst)
        copy_optional_license(src, dst)
        entry: dict[str, Any] = {
            "type": "js",
            "external_url": external_url,
            "relative_package_path": rel,
        }
        if async_val is not None:
            entry["async"] = async_val
        if dynamic is not None:
            entry["dynamic"] = dynamic
        resources.append(entry)

    # dash_core_components (async chunks, maps, main & shared bundles)
    for chunk in DCC_ASYNC_RESOURCES:
        add_dash_file(
            f"dcc/async-{chunk}.js",
            f"https://unpkg.com/dash-core-components@{dcc_version}/dash_core_components/async-{chunk}.js",
            async_val=True,
        )
    for chunk in DCC_ASYNC_RESOURCES:
        add_dash_file(
            f"dcc/async-{chunk}.js.map",
            f"https://unpkg.com/dash-core-components@{dcc_version}/dash_core_components/async-{chunk}.js.map",
            dynamic=True,
            optional=True,
        )
    add_dash_file(
        "dcc/dash_core_components.js",
        f"https://unpkg.com/dash-core-components@{dcc_version}/dash_core_components/dash_core_components.js",
    )
    add_dash_file(
        "dcc/dash_core_components.js.map",
        f"https://unpkg.com/dash-core-components@{dcc_version}/dash_core_components/dash_core_components.js.map",
        dynamic=True,
        optional=True,
    )
    add_dash_file(
        "dcc/dash_core_components-shared.js",
        f"https://unpkg.com/dash-core-components@{dcc_version}/dash_core_components/dash_core_components-shared.js",
    )
    add_dash_file(
        "dcc/dash_core_components-shared.js.map",
        f"https://unpkg.com/dash-core-components@{dcc_version}/dash_core_components/dash_core_components-shared.js.map",
        dynamic=True,
        optional=True,
    )
    # Attach the development validators after their component constructors are loaded.
    proptypes_src = dash_dir / "dcc/proptypes.js"
    if proptypes_src.is_file():
        copy_file(proptypes_src, deps_root / "dcc/proptypes.js")
        resources.append({"type": "js", "dev_package_path": "dcc/proptypes.js"})

    # dash_html_components
    add_dash_file(
        "html/dash_html_components.min.js",
        f"https://unpkg.com/dash-html-components@{html_version}/dash_html_components/dash_html_components.min.js",
    )
    add_dash_file(
        "html/dash_html_components.min.js.map",
        f"https://unpkg.com/dash-html-components@{html_version}/dash_html_components/dash_html_components.min.js.map",
        dynamic=True,
        optional=True,
    )

    # dash_table
    for chunk in DASH_TABLE_ASYNC_RESOURCES:
        add_dash_file(
            f"dash_table/async-{chunk}.js",
            f"https://unpkg.com/dash-table@{table_version}/dash_table/async-{chunk}.js",
            async_val=True,
        )
    for chunk in DASH_TABLE_ASYNC_RESOURCES:
        add_dash_file(
            f"dash_table/async-{chunk}.js.map",
            f"https://unpkg.com/dash-table@{table_version}/dash_table/async-{chunk}.js.map",
            dynamic=True,
            optional=True,
        )
    add_dash_file(
        "dash_table/bundle.js",
        f"https://unpkg.com/dash-table@{table_version}/dash_table/bundle.js",
    )
    add_dash_file(
        "dash_table/bundle.js.map",
        f"https://unpkg.com/dash-table@{table_version}/dash_table/bundle.js.map",
        dynamic=True,
        optional=True,
    )

    return {
        "version": dash_version,
        "build": build_number,
        "embedded_components": [pkg_name for pkg_name, _, _ in COMPONENT_PACKAGES],
        "deps": [
            {
                "namespace": "dash",
                "resources": resources,
            }
        ],
    }


def verify_output(out_dir: Path) -> None:
    dash_meta = read_json(out_dir / "dash.yaml")
    renderer_meta = read_json(out_dir / "dash_renderer.yaml")

    # Verify all dash_deps references exist
    dash_deps = out_dir / "dash_deps"
    dash_resources = dash_meta["deps"][0]["resources"]
    for res in dash_resources:
        assert not ("dynamic" in res and "async" in res), f"Both dynamic and async set: {res}"
        assert res.get("relative_package_path") or res.get("dev_package_path"), f"Missing path: {res}"
        for key in ("relative_package_path", "dev_package_path"):
            if key in res:
                p = dash_deps / res[key]
                assert p.is_file() and p.stat().st_size > 0, f"Missing or empty resource: {p}"

    # Verify plotly.min.js is eager and precedes all dcc bundles
    plotly_idx = next(
        i for i, r in enumerate(dash_resources) if r.get("relative_package_path") == "dcc/plotly.min.js"
    )
    dcc_idx = next(
        i
        for i, r in enumerate(dash_resources)
        if r.get("relative_package_path") == "dcc/dash_core_components.js"
    )
    plotly_res = dash_resources[plotly_idx]
    assert "async" not in plotly_res and "dynamic" not in plotly_res, "plotly.min.js must be eager"
    assert plotly_idx < dcc_idx, "plotly.min.js must precede dcc/dash_core_components.js"

    # Verify all dash_renderer_deps references exist and React + shim ordering
    renderer_deps = out_dir / "dash_renderer_deps"
    for mode in ("prod", "dev"):
        entries = renderer_meta["js_dist_dependencies"][mode]
        paths = [e["relative_package_path"] for e in entries]
        react_dom_idx = next(i for i, p in enumerate(paths) if "react-dom@" in p)
        shim_idx = next(i for i, p in enumerate(paths) if p.endswith("react-shim.min.js"))
        assert shim_idx == react_dom_idx + 1, f"react-shim must immediately follow react-dom in {mode}"
        for p_rel in paths:
            p = renderer_deps / p_rel
            assert p.is_file() and p.stat().st_size > 0, f"Missing or empty renderer dep: {p}"

    for res in renderer_meta["deps"][0]["resources"]:
        assert not ("dynamic" in res and "async" in res), f"Both dynamic and async set: {res}"
        for key in ("relative_package_path", "dev_package_path"):
            if key in res:
                p = renderer_deps / res[key]
                assert p.is_file() and p.stat().st_size > 0, f"Missing or empty renderer resource: {p}"

    # Verify embedded component metadata YAMLs
    for pkg_name in dash_meta["embedded_components"]:
        cmeta = read_json(out_dir / f"{pkg_name}.yaml")
        assert cmeta["name"] == pkg_name
        assert cmeta["version"]
        assert cmeta["prefix"]
        assert len(cmeta["components"]) > 0


def main() -> int:
    script_dir = Path(__file__).resolve().parent
    dashnext_root = script_dir.parent
    vendor_root = dashnext_root.parent

    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--dash-dir",
        type=Path,
        default=vendor_root / "dash" / "dash",
        help="Path to vendored dash/dash Python package directory",
    )
    parser.add_argument(
        "--plotly-js",
        type=Path,
        default=vendor_root / "plotly.js" / "dist" / "plotly.min.js",
        help="Path to vendored plotly.js dist/plotly.min.js",
    )
    parser.add_argument(
        "--plotly-package-json",
        type=Path,
        default=vendor_root / "plotly.js" / "package.json",
        help="Path to vendored plotly.js package.json",
    )
    parser.add_argument(
        "--output-dir",
        type=Path,
        default=dashnext_root / "resources",
        help="Output resources directory",
    )
    parser.add_argument(
        "--react-version",
        default="18.3.1",
        help="React/ReactDOM version from vendor/dash/dash/deps (default: 18.3.1)",
    )
    parser.add_argument(
        "--build",
        type=int,
        default=0,
        help="Build number written to dash.yaml (default: 0)",
    )
    args = parser.parse_args()

    out_dir: Path = args.output_dir.resolve()
    # --output-dir can point at an existing checkout. Only replace generated files.
    out_dir.mkdir(parents=True, exist_ok=True)

    dash_meta = build_dash_bundle(
        args.dash_dir.resolve(),
        args.plotly_js.resolve(),
        args.plotly_package_json.resolve(),
        out_dir,
        args.build,
    )
    write_yaml_json(out_dir / "dash.yaml", dash_meta)

    renderer_meta = build_renderer_bundle(
        args.dash_dir.resolve(), out_dir, args.react_version
    )
    write_yaml_json(out_dir / "dash_renderer.yaml", renderer_meta)

    comp_counts: dict[str, tuple[str, int]] = {}
    for pkg_name, subdir, prefix in COMPONENT_PACKAGES:
        cmeta = build_components_yaml(args.dash_dir.resolve(), pkg_name, subdir, prefix)
        write_yaml_json(out_dir / f"{pkg_name}.yaml", cmeta)
        comp_counts[pkg_name] = (cmeta["version"], len(cmeta["components"]))

    verify_output(out_dir)

    print(f"Generated DashNext.jl resources in {out_dir}")
    print(f"  dash: {dash_meta['version']} ({len(dash_meta['deps'][0]['resources'])} resources)")
    print(
        f"  dash_renderer: {renderer_meta['version']} "
        f"(react {args.react_version} + react-shim, {len(renderer_meta['deps'][0]['resources'])} renderer resources)"
    )
    for pkg_name, (ver, count) in comp_counts.items():
        print(f"  {pkg_name}: {ver} ({count} components)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
