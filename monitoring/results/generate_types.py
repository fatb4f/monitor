"""Generate stdlib TypedDict transport types for an already CUE-validated run."""

from __future__ import annotations

import argparse
from dataclasses import dataclass
import heapq
import json
import keyword
import os
from pathlib import Path
import re
import shutil
import subprocess
from typing import Any

ROOT = Path(__file__).resolve().parents[2]
SCHEMA_PACKAGE = "./monitoring/results"
SCHEMA_EXPRESSION = "#RunFields"
ROOT_CLASS_NAME = "Run"
MIN_CUE_VERSION = (0, 19, 0)
MAX_LINE_LENGTH = 88

_NON_TYPE_KEYS = frozenset({
    "$comment",
    "description",
    "exclusiveMaximum",
    "exclusiveMinimum",
    "format",
    "maxItems",
    "maxLength",
    "maximum",
    "minItems",
    "minLength",
    "minimum",
    "multipleOf",
    "not",
    "pattern",
    "title",
    "uniqueItems",
})

_DEFS_PREFIX = "#/$defs/"


def _parse_cue_version(text: str) -> tuple[int, int, int] | None:
    for pattern in (
        r"CUE language version v(\d+)\.(\d+)\.(\d+)",
        r"cue version v(\d+)\.(\d+)\.(\d+)",
    ):
        match = re.search(pattern, text)
        if match:
            return (int(match.group(1)), int(match.group(2)), int(match.group(3)))
    return None


def resolve_cue_bin() -> str:
    """Resolve the CUE binary, honoring explicit CUE_BIN before host search paths."""
    env_val = os.environ.get("CUE_BIN", "").strip()
    if env_val:
        path = Path(env_val)
        if path.is_file() and os.access(path, os.X_OK):
            return str(path)
        found = shutil.which(env_val)
        if found:
            return found
        raise FileNotFoundError(
            f"CUE_BIN={env_val!r} is not executable (run: bash scripts/install_cue_master.sh)"
        )

    home = Path.home()
    search_dirs: list[Path] = [
        home / ".local" / "bin",
        home / ".local" / "share" / "go" / "bin",
    ]
    if os.environ.get("GOBIN"):
        search_dirs.append(Path(os.environ["GOBIN"]))
    for entry in os.environ.get("PATH", "").split(os.pathsep):
        if entry:
            search_dirs.append(Path(entry))

    candidates: list[Path] = []
    seen: set[Path] = set()
    for directory in search_dirs:
        candidate = directory / "cue"
        try:
            resolved = candidate.resolve()
        except OSError:
            continue
        if resolved in seen:
            continue
        if candidate.is_file() and os.access(candidate, os.X_OK):
            seen.add(resolved)
            candidates.append(candidate)

    for candidate in candidates:
        proc = subprocess.run(
            [str(candidate), "version"],
            capture_output=True,
            text=True,
            check=False,
        )
        ver = _parse_cue_version(proc.stdout + "\n" + proc.stderr)
        if proc.returncode == 0 and ver is not None and ver >= MIN_CUE_VERSION:
            return str(candidate)

    if candidates:
        return str(candidates[0])
    raise FileNotFoundError(
        "cue binary not found; set CUE_BIN or run: bash scripts/install_cue_master.sh"
    )


def _canonical_json(value: Any) -> str:
    return json.dumps(value, sort_keys=True, separators=(",", ":"), ensure_ascii=False)


def _sort_data(value: Any) -> Any:
    if isinstance(value, dict):
        return {k: _sort_data(value[k]) for k in sorted(value)}
    if isinstance(value, list):
        return [_sort_data(item) for item in value]
    return value


def _strip_facets(node: Any) -> Any:
    if not isinstance(node, dict):
        return _sort_data(node)

    out: dict[str, Any] = {}
    for key in sorted(node):
        if key in _NON_TYPE_KEYS:
            continue
        val = node[key]
        if key == "properties" and isinstance(val, dict):
            out[key] = {prop: _strip_facets(val[prop]) for prop in sorted(val)}
        elif key == "$defs" and isinstance(val, dict):
            out[key] = {name: _strip_facets(val[name]) for name in sorted(val)}
        elif key in ("items", "additionalProperties"):
            out[key] = _strip_facets(val) if isinstance(val, dict) else val
        elif key in ("prefixItems", "anyOf", "oneOf", "allOf") and isinstance(val, list):
            out[key] = [_strip_facets(item) for item in val]
        elif key == "required" and isinstance(val, list):
            req = sorted(set(val))
            if req:
                out[key] = req
        elif key == "enum" and isinstance(val, list):
            deduped: list[Any] = []
            seen_keys: set[str] = set()
            for item in val:
                marker = _canonical_json(item)
                if marker not in seen_keys:
                    seen_keys.add(marker)
                    deduped.append(_sort_data(item))
            out[key] = deduped
        else:
            out[key] = _sort_data(val)

    if (
        out.get("type") == "array"
        and isinstance(out.get("prefixItems"), list)
        and "items" in out
        and all(item == out["items"] for item in out["prefixItems"])
    ):
        del out["prefixItems"]

    return {k: out[k] for k in sorted(out)}


def _is_leaf_schema(schema: dict[str, Any]) -> bool:
    if "$ref" in schema:
        return False
    if any(k in schema for k in ("properties", "additionalProperties", "anyOf", "oneOf", "allOf", "items")):
        return False
    return "type" in schema or "enum" in schema or "const" in schema


def _resolve_leaf(schema: dict[str, Any], defs: dict[str, dict[str, Any]]) -> dict[str, Any] | None:
    current = schema
    visited: set[str] = set()
    while isinstance(current, dict) and set(current.keys()) == {"$ref"}:
        ref = current["$ref"]
        if not isinstance(ref, str) or not ref.startswith(_DEFS_PREFIX):
            return None
        target = ref[len(_DEFS_PREFIX):]
        if target in visited or target not in defs:
            return None
        visited.add(target)
        current = defs[target]
    if isinstance(current, dict) and _is_leaf_schema(current):
        return current
    return None


def _to_pascal(name: str) -> str:
    parts = [part for part in re.split(r"[^A-Za-z0-9]+", name) if part]
    if not parts:
        raise ValueError(f"cannot derive Python identifier from {name!r}")
    ident = "".join(part[0].upper() + part[1:] for part in parts)
    if ident[0].isdigit() or keyword.iskeyword(ident):
        ident = f"Model{ident}"
    return ident


def _rewrite_refs(node: Any, rename_map: dict[str, str]) -> Any:
    if isinstance(node, dict):
        out: dict[str, Any] = {}
        for key in sorted(node):
            val = node[key]
            if key == "$ref" and isinstance(val, str) and val.startswith(_DEFS_PREFIX):
                target = val[len(_DEFS_PREFIX):]
                out[key] = _DEFS_PREFIX + rename_map.get(target, target)
            elif key == "properties" and isinstance(val, dict):
                out[key] = {prop: _rewrite_refs(val[prop], rename_map) for prop in sorted(val)}
            elif key == "$defs" and isinstance(val, dict):
                out[key] = {name: _rewrite_refs(val[name], rename_map) for name in sorted(val)}
            else:
                out[key] = _rewrite_refs(val, rename_map)
        return out
    if isinstance(node, list):
        return [_rewrite_refs(item, rename_map) for item in node]
    return node


def _collect_refs(node: Any, found: set[str]) -> None:
    if isinstance(node, dict):
        for key, val in node.items():
            if key == "$ref" and isinstance(val, str) and val.startswith(_DEFS_PREFIX):
                found.add(val[len(_DEFS_PREFIX):])
            elif key == "properties" and isinstance(val, dict):
                for prop_schema in val.values():
                    _collect_refs(prop_schema, found)
            elif key != "$defs":
                _collect_refs(val, found)
    elif isinstance(node, list):
        for item in node:
            _collect_refs(item, found)


def canonicalize(schema: dict[str, Any]) -> dict[str, Any]:
    """Return a deterministic, transport-canonical JSON Schema from CUE output."""
    cleaned = _strip_facets(schema)
    if not isinstance(cleaned, dict):
        raise ValueError("top-level JSON schema must be an object")

    defs: dict[str, dict[str, Any]] = cleaned.get("$defs", {})
    if defs:
        by_local: dict[str, list[str]] = {}
        for name in sorted(defs):
            local = name.rsplit(".", 1)[-1]
            by_local.setdefault(local, []).append(name)

        rename_map: dict[str, str] = {}
        new_defs: dict[str, dict[str, Any]] = {}
        used_names: set[str] = {name for name in defs if "." not in name}

        for local in sorted(by_local):
            group = by_local[local]
            dotted = [name for name in group if "." in name]
            if not dotted:
                safe = local if (local.isidentifier() and not keyword.iskeyword(local)) else _to_pascal(local)
                if safe != local:
                    candidate = safe
                    suffix = 2
                    while candidate in used_names:
                        candidate = f"{safe}{suffix}"
                        suffix += 1
                    used_names.add(candidate)
                    rename_map[local] = candidate
                    new_defs[candidate] = defs[local]
                else:
                    new_defs[local] = defs[local]
                continue

            resolved_variants = [
                _resolve_leaf(defs[name], defs) or defs[name] for name in group
            ]
            signatures = {_canonical_json(variant) for variant in resolved_variants}
            if len(signatures) == 1:
                if local.isidentifier() and not keyword.iskeyword(local):
                    canonical_name = local
                else:
                    base = _to_pascal(local)
                    canonical_name = base
                    suffix = 2
                    while canonical_name in used_names:
                        canonical_name = f"{base}{suffix}"
                        suffix += 1
                for old_name in group:
                    rename_map[old_name] = canonical_name
                new_defs[canonical_name] = resolved_variants[0]
                used_names.add(canonical_name)
            else:
                if local in defs:
                    new_defs[local] = defs[local]
                for old_name in dotted:
                    base = _to_pascal(old_name)
                    candidate = base
                    suffix = 2
                    while candidate in used_names:
                        candidate = f"{base}{suffix}"
                        suffix += 1
                    used_names.add(candidate)
                    rename_map[old_name] = candidate
                    new_defs[candidate] = defs[old_name]

        cleaned = {k: v for k, v in cleaned.items() if k != "$defs"}
        if rename_map:
            cleaned = _rewrite_refs(cleaned, rename_map)
            new_defs = {
                name: _rewrite_refs(defn, rename_map) for name, defn in sorted(new_defs.items())
            }

        reachable: set[str] = set()
        queue: list[str] = []
        root_refs: set[str] = set()
        _collect_refs(cleaned, root_refs)
        for ref in sorted(root_refs):
            if ref in new_defs and ref not in reachable:
                reachable.add(ref)
                queue.append(ref)
        while queue:
            current = queue.pop()
            nested_refs: set[str] = set()
            _collect_refs(new_defs[current], nested_refs)
            for ref in sorted(nested_refs):
                if ref in new_defs and ref not in reachable:
                    reachable.add(ref)
                    queue.append(ref)

        if reachable:
            cleaned["$defs"] = {name: new_defs[name] for name in sorted(reachable)}

    return {k: cleaned[k] for k in sorted(cleaned)}


class _TypeExpr:
    def deps(self) -> frozenset[str]:
        raise NotImplementedError

    def typing_imports(self) -> frozenset[str]:
        raise NotImplementedError

    def inline(self) -> str:
        raise NotImplementedError

    def multiline(self, indent: int) -> str:
        return self.inline()


@dataclass(frozen=True)
class _NameExpr(_TypeExpr):
    name: str
    is_decl_ref: bool = False
    typing_symbol: str | None = None

    def deps(self) -> frozenset[str]:
        return frozenset({self.name}) if self.is_decl_ref else frozenset()

    def typing_imports(self) -> frozenset[str]:
        return frozenset({self.typing_symbol}) if self.typing_symbol else frozenset()

    def inline(self) -> str:
        return self.name


@dataclass(frozen=True)
class _LiteralExpr(_TypeExpr):
    values: tuple[Any, ...]

    def deps(self) -> frozenset[str]:
        return frozenset()

    def typing_imports(self) -> frozenset[str]:
        return frozenset({"Literal"})

    def inline(self) -> str:
        inner = ", ".join(repr(v) for v in self.values)
        return f"Literal[{inner}]"

    def multiline(self, indent: int) -> str:
        pad = " " * (indent + 4)
        close_pad = " " * indent
        lines = [f"{pad}{repr(v)}," for v in self.values]
        return "Literal[\n" + "\n".join(lines) + f"\n{close_pad}]"


@dataclass(frozen=True)
class _GenericExpr(_TypeExpr):
    name: str
    args: tuple[_TypeExpr, ...]
    is_typing_import: bool = False

    def deps(self) -> frozenset[str]:
        result: set[str] = set()
        for arg in self.args:
            result.update(arg.deps())
        return frozenset(result)

    def typing_imports(self) -> frozenset[str]:
        result: set[str] = {self.name} if self.is_typing_import else set()
        for arg in self.args:
            result.update(arg.typing_imports())
        return frozenset(result)

    def inline(self) -> str:
        inner = ", ".join(arg.inline() for arg in self.args)
        return f"{self.name}[{inner}]"

    def multiline(self, indent: int) -> str:
        pad = " " * (indent + 4)
        close_pad = " " * indent
        rendered_args: list[str] = []
        for arg in self.args:
            one_line = arg.inline()
            if len(pad) + len(one_line) <= MAX_LINE_LENGTH:
                rendered_args.append(f"{pad}{one_line}")
            else:
                rendered_args.append(f"{pad}{arg.multiline(indent + 4)}")
        if len(rendered_args) == 1:
            return f"{self.name}[\n{rendered_args[0]}\n{close_pad}]"
        return f"{self.name}[\n" + ",\n".join(rendered_args) + f",\n{close_pad}]"


@dataclass(frozen=True)
class _UnionExpr(_TypeExpr):
    members: tuple[_TypeExpr, ...]

    def deps(self) -> frozenset[str]:
        result: set[str] = set()
        for member in self.members:
            result.update(member.deps())
        return frozenset(result)

    def typing_imports(self) -> frozenset[str]:
        result: set[str] = set()
        for member in self.members:
            result.update(member.typing_imports())
        return frozenset(result)

    def inline(self) -> str:
        return " | ".join(member.inline() for member in self.members)

    def multiline(self, indent: int) -> str:
        pad = " " * (indent + 4)
        close_pad = " " * indent
        lines = [f"{pad}{self.members[0].inline()}"]
        for member in self.members[1:]:
            lines.append(f"{pad}| {member.inline()}")
        return "(\n" + "\n".join(lines) + f"\n{close_pad})"


def _make_union(exprs: list[_TypeExpr]) -> _TypeExpr:
    flat: list[_TypeExpr] = []
    seen: set[str] = set()
    for expr in exprs:
        parts = expr.members if isinstance(expr, _UnionExpr) else (expr,)
        for part in parts:
            key = part.inline()
            if key not in seen:
                seen.add(key)
                flat.append(part)
    if not flat:
        raise ValueError("empty union expression")
    if len(flat) == 1:
        return flat[0]
    return _UnionExpr(tuple(flat))


def _natural_sort_key(name: str) -> tuple[Any, ...]:
    return tuple(int(part) if part.isdigit() else part for part in re.split(r"(\d+)", name))


@dataclass
class _Declaration:
    name: str
    deps: frozenset[str]
    typing_imports: frozenset[str]
    code: str
    is_root: bool = False


class _TypedDictRenderer:
    def __init__(self, schema: dict[str, Any], root_name: str) -> None:
        self.schema = schema
        self.root_name = root_name
        self.defs: dict[str, dict[str, Any]] = schema.get("$defs", {})
        self.decls: dict[str, _Declaration] = {}
        self.lifted_schemas: dict[str, str] = {}
        self.reserved_names: set[str] = set(self.defs.keys()) | {root_name}

    def render(self) -> str:
        for name in sorted(self.defs):
            self._emit_named(name, self.defs[name], is_root=False)

        root_body = {k: v for k, v in self.schema.items() if k != "$defs"}
        self._emit_named(self.root_name, root_body, is_root=True)

        ordered = self._topological_order()
        typing_imports: set[str] = set()
        for decl in ordered:
            typing_imports.update(decl.typing_imports)

        lines: list[str] = [
            f"# Generated by monitoring/results/generate_types.py from {SCHEMA_PACKAGE}{SCHEMA_EXPRESSION}.",
            "# Do not edit; run `python3 monitoring/results/generate_types.py` to regenerate.",
            "",
            "from __future__ import annotations",
        ]
        if typing_imports:
            lines.extend(["", f"from typing import {', '.join(sorted(typing_imports))}"])

        body = "\n\n\n".join(decl.code for decl in ordered)
        return "\n".join(lines) + "\n\n\n" + body + "\n"

    def _allocate_lifted_name(
        self, candidate: str, fallback_prefix: str, obj_schema: dict[str, Any]
    ) -> tuple[str, bool]:
        signature = _canonical_json(obj_schema)
        if candidate in self.lifted_schemas and self.lifted_schemas[candidate] == signature:
            return candidate, False

        name = candidate
        if name in self.reserved_names:
            prefixed = f"{fallback_prefix}{candidate}"
            if prefixed in self.lifted_schemas and self.lifted_schemas[prefixed] == signature:
                return prefixed, False
            name = prefixed
            suffix = 2
            while name in self.reserved_names:
                name = f"{prefixed}{suffix}"
                suffix += 1

        self.reserved_names.add(name)
        self.lifted_schemas[name] = signature
        return name, True

    def _emit_named(self, name: str, schema: dict[str, Any], *, is_root: bool) -> None:
        if name in self.decls:
            return
        if self._is_typeddict_object(schema):
            self._emit_typeddict(name, schema, is_root=is_root)
            return

        expr = self._render_expr(schema, owner_name=name, prop_hint="")
        prefix = f"{name} = "
        inline = expr.inline()
        if len(prefix) + len(inline) <= MAX_LINE_LENGTH:
            code = f"{prefix}{inline}"
        else:
            code = f"{prefix}{expr.multiline(indent=0)}"
        self.decls[name] = _Declaration(
            name=name,
            deps=expr.deps() - {name},
            typing_imports=expr.typing_imports(),
            code=code,
            is_root=is_root,
        )

    def _is_typeddict_object(self, schema: dict[str, Any]) -> bool:
        if schema.get("type") != "object":
            return False
        if "properties" in schema:
            if isinstance(schema.get("additionalProperties"), dict):
                raise ValueError(
                    "object schema with both 'properties' and schema 'additionalProperties' "
                    "cannot be represented as a Python 3.12 stdlib TypedDict"
                )
            return True
        return schema.get("additionalProperties") is False

    def _emit_typeddict(self, name: str, schema: dict[str, Any], *, is_root: bool) -> None:
        properties: dict[str, dict[str, Any]] = schema.get("properties", {})
        required = set(schema.get("required", ()))

        field_exprs: list[tuple[str, _TypeExpr]] = []
        deps: set[str] = set()
        typing_imports: set[str] = {"TypedDict"}

        for prop_name in sorted(properties):
            prop_schema = properties[prop_name]
            prop_expr = self._render_expr(prop_schema, owner_name=name, prop_hint=prop_name)
            if prop_name not in required:
                prop_expr = _GenericExpr("NotRequired", (prop_expr,), is_typing_import=True)
            field_exprs.append((prop_name, prop_expr))
            deps.update(prop_expr.deps())
            typing_imports.update(prop_expr.typing_imports())

        if not field_exprs:
            code = f"class {name}(TypedDict):\n    pass"
        elif all(prop.isidentifier() and not keyword.iskeyword(prop) for prop, _ in field_exprs):
            lines = [f"class {name}(TypedDict):"]
            for prop_name, expr in field_exprs:
                prefix = f"    {prop_name}: "
                inline = expr.inline()
                if len(prefix) + len(inline) <= MAX_LINE_LENGTH:
                    lines.append(f"{prefix}{inline}")
                else:
                    lines.append(f"{prefix}{expr.multiline(indent=4)}")
            code = "\n".join(lines)
        else:
            lines = [f"{name} = TypedDict(", f"    {name!r},", "    {"]
            for prop_name, expr in field_exprs:
                prefix = f"        {prop_name!r}: "
                inline = expr.inline()
                if len(prefix) + len(inline) + 1 <= MAX_LINE_LENGTH:
                    lines.append(f"{prefix}{inline},")
                else:
                    lines.append(f"{prefix}{expr.multiline(indent=8)},")
            lines.extend(["    },", ")"])
            code = "\n".join(lines)

        self.decls[name] = _Declaration(
            name=name,
            deps=deps - {name},
            typing_imports=frozenset(typing_imports),
            code=code,
            is_root=is_root,
        )

    def _render_literal_values(self, values: list[Any]) -> _TypeExpr:
        if not values:
            raise ValueError("empty enum/const values")
        has_none = False
        literal_vals: list[Any] = []
        for val in values:
            if val is None:
                has_none = True
            elif isinstance(val, (bool, int, str)):
                literal_vals.append(val)
            else:
                raise ValueError(f"unsupported Literal value in JSON schema: {val!r}")
        parts: list[_TypeExpr] = []
        if literal_vals:
            parts.append(_LiteralExpr(tuple(literal_vals)))
        if has_none:
            parts.append(_NameExpr("None"))
        return _make_union(parts)

    def _render_expr(self, schema: dict[str, Any], *, owner_name: str, prop_hint: str) -> _TypeExpr:
        if not isinstance(schema, dict):
            raise ValueError(f"expected JSON schema object, got {type(schema).__name__}")

        if "$ref" in schema:
            ref = schema["$ref"]
            if not isinstance(ref, str) or not ref.startswith(_DEFS_PREFIX):
                raise ValueError(f"unsupported $ref: {ref!r}")
            target = ref[len(_DEFS_PREFIX):]
            if target not in self.defs:
                raise ValueError(f"unresolved $ref: {ref!r}")
            return _NameExpr(target, is_decl_ref=True)

        if "const" in schema:
            return self._render_literal_values([schema["const"]])

        if "enum" in schema:
            return self._render_literal_values(schema["enum"])

        for union_key in ("anyOf", "oneOf"):
            if union_key in schema:
                branches = schema[union_key]
                if not isinstance(branches, list) or not branches:
                    raise ValueError(f"invalid {union_key} in schema for {owner_name}")
                rendered: list[_TypeExpr] = []
                base = f"{owner_name}{_to_pascal(prop_hint)}" if prop_hint else owner_name
                for idx, branch in enumerate(branches, start=1):
                    if isinstance(branch, dict) and self._is_typeddict_object(branch):
                        variant_name, created = self._allocate_lifted_name(
                            f"{base}{idx}", owner_name, branch
                        )
                        if created:
                            self._emit_typeddict(variant_name, branch, is_root=False)
                        rendered.append(_NameExpr(variant_name, is_decl_ref=True))
                    else:
                        rendered.append(
                            self._render_expr(branch, owner_name=f"{base}{idx}", prop_hint="")
                        )
                return _make_union(rendered)

        if "allOf" in schema:
            branches = schema["allOf"]
            if not isinstance(branches, list) or not branches:
                raise ValueError(f"invalid allOf in schema for {owner_name}")
            if len(branches) == 1:
                return self._render_expr(branches[0], owner_name=owner_name, prop_hint=prop_hint)
            raise ValueError(f"unsupported multi-branch allOf in schema for {owner_name}")

        schema_type = schema.get("type")
        if isinstance(schema_type, list):
            parts = [
                self._render_expr({**schema, "type": single}, owner_name=owner_name, prop_hint=prop_hint)
                for single in schema_type
            ]
            return _make_union(parts)

        if schema_type == "string":
            return _NameExpr("str")
        if schema_type == "integer":
            return _NameExpr("int")
        if schema_type == "number":
            return _NameExpr("float")
        if schema_type == "boolean":
            return _NameExpr("bool")
        if schema_type == "null":
            return _NameExpr("None")

        if schema_type == "array":
            if "prefixItems" in schema:
                raise ValueError(f"unsupported heterogeneous prefixItems in schema for {owner_name}")
            item_schema = schema.get("items")
            if isinstance(item_schema, dict):
                item_hint = f"{prop_hint}_item" if prop_hint else "item"
                item_expr = self._render_expr(item_schema, owner_name=owner_name, prop_hint=item_hint)
            else:
                item_expr = _NameExpr("Any", typing_symbol="Any")
            return _GenericExpr("list", (item_expr,))

        if schema_type == "object":
            if self._is_typeddict_object(schema):
                candidate = _to_pascal(prop_hint) if prop_hint else f"{owner_name}Object"
                lifted_name, created = self._allocate_lifted_name(candidate, owner_name, schema)
                if created:
                    self._emit_typeddict(lifted_name, schema, is_root=False)
                return _NameExpr(lifted_name, is_decl_ref=True)
            additional = schema.get("additionalProperties")
            if isinstance(additional, dict):
                val_hint = f"{prop_hint}_value" if prop_hint else "value"
                val_expr = self._render_expr(additional, owner_name=owner_name, prop_hint=val_hint)
            else:
                val_expr = _NameExpr("Any", typing_symbol="Any")
            return _GenericExpr("dict", (_NameExpr("str"), val_expr))

        raise ValueError(f"unsupported JSON schema construct in {owner_name}: {schema!r}")

    def _topological_order(self) -> list[_Declaration]:
        in_degree: dict[str, int] = {name: 0 for name in self.decls}
        dependents: dict[str, list[str]] = {name: [] for name in self.decls}
        for name, decl in self.decls.items():
            for dep in decl.deps:
                if dep in self.decls:
                    in_degree[name] += 1
                    dependents[dep].append(name)

        heap: list[tuple[bool, tuple[Any, ...], str]] = []
        for name, degree in in_degree.items():
            if degree == 0:
                decl = self.decls[name]
                heapq.heappush(heap, (decl.is_root, _natural_sort_key(name), name))

        ordered: list[_Declaration] = []
        while heap:
            _, _, name = heapq.heappop(heap)
            ordered.append(self.decls[name])
            for dependent in dependents[name]:
                in_degree[dependent] -= 1
                if in_degree[dependent] == 0:
                    dep_decl = self.decls[dependent]
                    heapq.heappush(heap, (dep_decl.is_root, _natural_sort_key(dependent), dependent))

        if len(ordered) < len(self.decls):
            emitted = {decl.name for decl in ordered}
            remaining = [
                self.decls[name]
                for name in sorted(
                    (n for n in self.decls if n not in emitted),
                    key=lambda n: (self.decls[n].is_root, _natural_sort_key(n)),
                )
            ]
            ordered.extend(remaining)
        return ordered


def render_typed_dicts(schema: dict[str, Any], root_name: str = ROOT_CLASS_NAME) -> str:
    """Render a canonicalized JSON Schema as zero-dependency stdlib TypedDict Python source."""
    return _TypedDictRenderer(canonicalize(schema), root_name=root_name).render()


def generate() -> bytes:
    """Export #RunFields from CUE as JSON Schema and render stdlib TypedDict Python bytes."""
    raw_schema = subprocess.check_output(
        [resolve_cue_bin(), "def", SCHEMA_PACKAGE, "-e", SCHEMA_EXPRESSION, "--out", "jsonschema"],
        cwd=ROOT,
    )
    canonical = canonicalize(json.loads(raw_schema))
    return _TypedDictRenderer(canonical, root_name=ROOT_CLASS_NAME).render().encode("utf-8")


def main(argv: list[str] | None = None) -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true")
    args = parser.parse_args(argv)
    path = Path(__file__).with_name("models.py")
    expected = generate()
    if args.check:
        if not path.exists() or path.read_bytes() != expected:
            parser.exit(1, "generated Monitoring types differ\n")
    else:
        path.write_bytes(expected)


if __name__ == "__main__":
    main()
