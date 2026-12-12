#!/usr/bin/env python3
"""Validate approved image deliverables; never generate or modify image files."""

import argparse
from datetime import datetime, timezone
import hashlib
import json
import os
from pathlib import Path
import sys
import tempfile
import uuid


def positive_int(value):
    return type(value) is int and value > 0


def normalize_format(value):
    if not isinstance(value, str):
        raise ValueError("format must be png, jpeg, jpg or webp")
    result = value.lower()
    if result == "jpg":
        result = "jpeg"
    if result not in {"png", "jpeg", "webp"}:
        raise ValueError("format must be png, jpeg, jpg or webp")
    return result


def load_specs(path, data):
    if not isinstance(data, dict):
        raise ValueError("specification must be an object")
    count = data.get("expected_count")
    entries = data.get("files")
    if not positive_int(count):
        raise ValueError("expected_count must be a positive integer")
    if not isinstance(entries, list) or not entries:
        raise ValueError("files must be a nonempty list")
    seen_ids, seen_paths, validated = set(), set(), []
    for entry in entries:
        if not isinstance(entry, dict):
            raise ValueError("each file specification must be an object")
        identity, raw_path = entry.get("id"), entry.get("path")
        if not isinstance(identity, str) or not identity.strip():
            raise ValueError("each file needs a nonempty string id")
        if not isinstance(raw_path, str) or not raw_path.strip():
            raise ValueError("each file needs a nonempty path")
        if not positive_int(entry.get("width")) or not positive_int(entry.get("height")):
            raise ValueError(f"{identity}: width and height must be positive integers")
        if "max_bytes" in entry and not positive_int(entry["max_bytes"]):
            raise ValueError(f"{identity}: max_bytes must be a positive integer")
        image_path = (path.parent / raw_path).resolve()
        if identity in seen_ids or image_path in seen_paths:
            raise ValueError("duplicate id or resolved file path")
        seen_ids.add(identity)
        seen_paths.add(image_path)
        validated.append({**entry, "path": image_path, "format": normalize_format(entry.get("format"))})
    return count, validated


def report_destination(input_path, output_path, data):
    """Reject aliases of protected inputs and unrelated existing documents."""
    destination = output_path.resolve()
    if destination.suffix.lower() != ".json":
        raise ValueError("report destination must use a .json extension")
    protected = [input_path]
    if isinstance(data, dict) and isinstance(data.get("files"), list):
        for entry in data["files"]:
            if isinstance(entry, dict) and isinstance(entry.get("path"), str):
                protected.append((input_path.parent / entry["path"]).resolve())
    for path in protected:
        if destination == path or (destination.exists() and path.exists() and destination.samefile(path)):
            raise ValueError("report must not overwrite or alias input specs or an image")
    if destination.exists():
        try:
            previous = json.loads(destination.read_text(encoding="utf-8"))
        except (OSError, ValueError) as exc:
            raise ValueError("existing destination is not a validator report") from exc
        if not isinstance(previous, dict) or previous.get("scope") != "mechanical_specifications_only":
            raise ValueError("refusing to overwrite an unrelated existing JSON file")
    return destination


def write_report(destination, report):
    """Atomic replacement prevents partial reports and hardlink write-through."""
    destination.parent.mkdir(parents=True, exist_ok=True)
    temporary = None
    try:
        with tempfile.NamedTemporaryFile(mode="w", encoding="utf-8", dir=destination.parent,
                                         prefix=".spec-check-", suffix=".tmp", delete=False) as handle:
            temporary = Path(handle.name)
            json.dump(report, handle, ensure_ascii=False, indent=2)
            handle.write("\n")
            handle.flush()
            os.fsync(handle.fileno())
        os.replace(temporary, destination)
    finally:
        if temporary is not None and temporary.exists():
            temporary.unlink()


def inspect_file(entry, image_module):
    path = entry["path"]
    result = {
        "id": entry["id"],
        "path": str(path),
        "expected": {key: entry[key] for key in ("width", "height", "format")},
        "actual": {},
        "errors": [],
    }
    errors = result["errors"]
    if "max_bytes" in entry:
        result["expected"]["max_bytes"] = entry["max_bytes"]
    try:
        if not path.is_file():
            errors.append("file is missing or is not a regular file")
        else:
            size = path.stat().st_size
            result["actual"]["bytes"] = size
            if size == 0:
                errors.append("file is empty")
            else:
                if "max_bytes" in entry and size > entry["max_bytes"]:
                    errors.append("file exceeds max_bytes")
                with image_module.open(path) as im:
                    actual_format = (im.format or "").lower()
                    im.verify()
                with image_module.open(path) as im:
                    im.load()
                    width, height = im.size
                    frames = getattr(im, "n_frames", 1)
                result["actual"].update(width=width, height=height, format=actual_format, frames=frames)
                if (width, height) != (entry["width"], entry["height"]):
                    errors.append("dimensions do not match approved specification")
                if actual_format != entry["format"]:
                    errors.append("encoded format does not match approved specification")
                if frames != 1:
                    errors.append("animated or multi-frame images are not supported")
                if path.suffix.lower() not in {".png", ".jpg", ".jpeg", ".webp"}:
                    errors.append("unsupported filename extension")
                elif normalize_format(path.suffix[1:]) != actual_format:
                    errors.append("filename extension does not match encoded format")
    except Exception as exc:
        errors.append(f"file cannot be fully decoded: {type(exc).__name__}")
    result["status"] = "failed" if errors else "passed"
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("specs", type=Path, help="approved specification JSON")
    parser.add_argument("--report", type=Path, help="optional JSON report destination")
    args = parser.parse_args()
    input_path = args.specs.resolve()
    report = {
        "status": "error", "scope": "mechanical_specifications_only", "files": [],
        "run_id": str(uuid.uuid4()),
        "checked_at": datetime.now(timezone.utc).isoformat(),
        "spec_path": str(input_path),
        "spec_sha256": None,
    }
    code = 2
    data = None
    try:
        from PIL import Image

        raw_specs = input_path.read_bytes()
        report["spec_sha256"] = hashlib.sha256(raw_specs).hexdigest()
        data = json.loads(raw_specs.decode("utf-8"))
        count, entries = load_specs(input_path, data)
        checked = [inspect_file(entry, Image) for entry in entries]
        errors = []
        if len(entries) != count:
            errors.append("listed file count does not match expected_count")
        existing_count = sum(entry["path"].is_file() for entry in entries)
        passed_count = sum(result["status"] == "passed" for result in checked)
        passed = not errors and passed_count == count
        report.update(
            status="passed" if passed else "failed",
            expected_count=count,
            listed_count=len(entries),
            existing_count=existing_count,
            passed_count=passed_count,
            errors=errors,
            files=checked,
        )
        code = 0 if passed else 1
    except (ValueError, OSError, ImportError) as exc:
        report["errors"] = [str(exc)]
    # Refresh stale reports on configuration failure, without overwriting inputs.
    if args.report:
        try:
            destination = report_destination(input_path, args.report, data)
            write_report(destination, report)
        except (OSError, ValueError) as exc:
            report["status"] = "error"
            report.setdefault("errors", []).append(f"cannot write report: {exc}")
            code = 2
    print(json.dumps(report, ensure_ascii=False, indent=2))
    return code


if __name__ == "__main__":
    sys.exit(main())
