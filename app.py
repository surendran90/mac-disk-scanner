#!/usr/bin/env python3
"""
Mac Disk Scanner — Local Web App
A Flask server that scans your Mac for large files, categorizes them
like macOS Storage settings, and lets you delete with confirmation.

Usage:
    pip3 install flask
    python3 app.py                  # Scans / with 100MB threshold
    python3 app.py --min-size 50    # 50MB threshold
    python3 app.py --path /Volumes/MyHDD   # External HDD
    python3 app.py --port 9090      # Custom port

Then open http://localhost:8080 in your browser.
"""

import os
import sys
import json
import time
import shutil
import argparse
import subprocess
import threading
from pathlib import Path
from datetime import datetime, timedelta
from collections import defaultdict

from flask import Flask, render_template, jsonify, request, send_from_directory

# ─────────────────────────────────────────────
# Config
# ─────────────────────────────────────────────
app = Flask(__name__, static_folder="static", template_folder="templates")

SCAN_STATE = {
    "status": "idle",       # idle | scanning | done | error
    "progress": "",
    "results": [],
    "summary": {},
    "disk_info": {},
    "started_at": None,
    "finished_at": None,
    "scan_path": "/",
    "min_size_mb": 100,
    "deleted_files": [],
    "total_scanned": 0,
}

SCAN_LOCK = threading.Lock()

# ─────────────────────────────────────────────
# Categorization (matches macOS Storage panel)
# ─────────────────────────────────────────────
HOME = os.path.expanduser("~")

def categorize(filepath):
    fp = filepath

    # Photos
    if any(fp.startswith(p) for p in [
        os.path.join(HOME, "Pictures"),
        os.path.join(HOME, "Photos"),
    ]) or ".photoslibrary" in fp or "iPhoto Library" in fp:
        return "Photos"

    # Applications
    if fp.startswith("/Applications") or fp.startswith(os.path.join(HOME, "Applications")) \
       or "/Contents/MacOS/" in fp or ".app/" in fp:
        return "Applications"

    # Documents
    if any(fp.startswith(os.path.join(HOME, d)) for d in ["Documents", "Desktop", "Downloads"]):
        return "Documents"

    # Developer
    dev_markers = [
        os.path.join(HOME, "Developer"),
        os.path.join(HOME, "Library/Developer"),
        "Xcode", "DerivedData", ".gradle", ".maven", ".npm", ".cargo",
        "node_modules", ".rustup", ".android", "Android Studio",
        "Homebrew", "/usr/local/Cellar", "/opt/homebrew",
        ".docker", "Docker.app", ".vscode", ".cursor",
    ]
    if any(marker in fp for marker in dev_markers):
        return "Developer"

    # System Data
    sys_markers = [
        "/Library/Caches", "/Library/Logs", "/Library/Application Support",
        "/Library/Containers", "/Library/Group Containers",
        "/Library/Mail", "/Library/Messages", "MobileSync/Backup",
        "/private/var/vm", "/private/var/db", ".sleepimage", ".swapfile",
        "/cores/", "/private/var/log", "/tmp/", "/private/tmp/",
    ]
    if any(marker in fp for marker in sys_markers):
        return "System Data"
    if fp.startswith(os.path.join(HOME, "Library")) or fp.startswith("/Library"):
        return "System Data"

    # macOS Data
    if fp.startswith("/System") or fp.startswith("/usr/lib") or fp.startswith("/usr/share") \
       or "/private/var/db/dyld" in fp:
        return "macOS Data"

    # Fallback
    if fp.startswith("/private/var") or fp.startswith("/usr") \
       or fp.startswith("/bin") or fp.startswith("/sbin"):
        return "System Data"

    return "Other"


def get_subcategory(filepath):
    """Detailed subcategory for System Data deep dive."""
    fp = filepath
    if "/Caches/" in fp or "/cache/" in fp.lower():
        return "Caches"
    if "MobileSync" in fp:
        return "iOS/iPad Backups"
    if ".log" in fp.lower() or "/Logs/" in fp:
        return "Log Files"
    if "/Application Support/" in fp:
        return "Application Support"
    if "sleepimage" in fp or "swapfile" in fp or "/var/vm/" in fp:
        return "VM / Swap / Sleep"
    if "Docker" in fp or ".docker" in fp:
        return "Docker"
    if "DerivedData" in fp:
        return "Xcode DerivedData"
    if "node_modules" in fp:
        return "node_modules"
    if ".gradle" in fp or ".maven" in fp:
        return "Build Caches"
    if ".cargo" in fp or ".rustup" in fp:
        return "Rust Toolchain"
    if "Homebrew" in fp or "/Cellar/" in fp:
        return "Homebrew"
    return "Other"


def human_size(size_bytes):
    """Convert bytes to human-readable string."""
    if size_bytes >= 1_073_741_824:
        return f"{size_bytes / 1_073_741_824:.2f} GB"
    elif size_bytes >= 1_048_576:
        return f"{size_bytes / 1_048_576:.2f} MB"
    elif size_bytes >= 1024:
        return f"{size_bytes / 1024:.2f} KB"
    return f"{size_bytes} B"


def get_file_extension(filepath):
    ext = os.path.splitext(filepath)[1].lower()
    return ext if ext else "(none)"


def get_disk_info(scan_path="/"):
    """Get disk usage info."""
    try:
        usage = shutil.disk_usage(scan_path)
        return {
            "total": usage.total,
            "used": usage.used,
            "free": usage.free,
            "total_human": human_size(usage.total),
            "used_human": human_size(usage.used),
            "free_human": human_size(usage.free),
            "used_percent": round((usage.used / usage.total) * 100, 1),
        }
    except Exception as e:
        return {"error": str(e)}


# ─────────────────────────────────────────────
# Scanner
# ─────────────────────────────────────────────
def scan_files(scan_path, min_size_mb):
    """Background scanner thread."""
    global SCAN_STATE

    with SCAN_LOCK:
        SCAN_STATE["status"] = "scanning"
        SCAN_STATE["started_at"] = time.time()
        SCAN_STATE["results"] = []
        SCAN_STATE["progress"] = "Starting scan..."
        SCAN_STATE["scan_path"] = scan_path
        SCAN_STATE["min_size_mb"] = min_size_mb
        SCAN_STATE["deleted_files"] = []
        SCAN_STATE["total_scanned"] = 0

    min_size_bytes = min_size_mb * 1_048_576
    results = []
    count = 0

    skip_prefixes = [
        "/System/Volumes/Data",
        "/.Spotlight-V100",
        "/.fseventsd",
        "/dev",
        "/proc",
    ]

    try:
        for root, dirs, files in os.walk(scan_path, followlinks=False):
            # Skip system virtual dirs
            if any(root.startswith(sp) for sp in skip_prefixes):
                continue

            # Update progress every 500 files
            count += len(files)
            if count % 500 == 0:
                SCAN_STATE["progress"] = f"Scanning... {count:,} files checked | {len(results)} large files found | Currently: {root[:80]}"
                SCAN_STATE["total_scanned"] = count

            for fname in files:
                filepath = os.path.join(root, fname)
                try:
                    stat = os.lstat(filepath)
                    if stat.st_size >= min_size_bytes:
                        category = categorize(filepath)
                        subcategory = get_subcategory(filepath)
                        results.append({
                            "path": filepath,
                            "size": stat.st_size,
                            "size_human": human_size(stat.st_size),
                            "modified": stat.st_mtime,
                            "modified_date": datetime.fromtimestamp(stat.st_mtime).strftime("%Y-%m-%d %H:%M"),
                            "modified_ago": _time_ago(stat.st_mtime),
                            "category": category,
                            "subcategory": subcategory,
                            "extension": get_file_extension(filepath),
                            "filename": fname,
                            "parent_dir": os.path.dirname(filepath),
                        })
                except (PermissionError, OSError, FileNotFoundError):
                    continue

        # Sort by size descending
        results.sort(key=lambda x: x["size"], reverse=True)

        # Assign rank
        for i, r in enumerate(results):
            r["rank"] = i + 1

        # Build summary
        summary = _build_summary(results)

        with SCAN_LOCK:
            SCAN_STATE["status"] = "done"
            SCAN_STATE["results"] = results
            SCAN_STATE["summary"] = summary
            SCAN_STATE["disk_info"] = get_disk_info(scan_path)
            SCAN_STATE["finished_at"] = time.time()
            SCAN_STATE["total_scanned"] = count
            duration = SCAN_STATE["finished_at"] - SCAN_STATE["started_at"]
            SCAN_STATE["progress"] = f"Scan complete in {duration:.1f}s — {len(results):,} large files found across {count:,} files scanned"

    except Exception as e:
        SCAN_STATE["status"] = "error"
        SCAN_STATE["progress"] = f"Error: {str(e)}"


def _time_ago(timestamp):
    delta = datetime.now() - datetime.fromtimestamp(timestamp)
    if delta.days > 365:
        years = delta.days // 365
        return f"{years}y ago"
    if delta.days > 30:
        months = delta.days // 30
        return f"{months}mo ago"
    if delta.days > 0:
        return f"{delta.days}d ago"
    hours = delta.seconds // 3600
    if hours > 0:
        return f"{hours}h ago"
    return "just now"


def _build_summary(results):
    """Build category and subcategory summaries."""
    cat_summary = defaultdict(lambda: {"count": 0, "total_size": 0, "files": []})
    subcat_summary = defaultdict(lambda: {"count": 0, "total_size": 0, "files": []})
    ext_summary = defaultdict(lambda: {"count": 0, "total_size": 0})

    for r in results:
        cat = r["category"]
        cat_summary[cat]["count"] += 1
        cat_summary[cat]["total_size"] += r["size"]
        if len(cat_summary[cat]["files"]) < 10:
            cat_summary[cat]["files"].append(r)

        subcat = r["subcategory"]
        subcat_summary[subcat]["count"] += 1
        subcat_summary[subcat]["total_size"] += r["size"]
        if len(subcat_summary[subcat]["files"]) < 10:
            subcat_summary[subcat]["files"].append(r)

        ext = r["extension"]
        ext_summary[ext]["count"] += 1
        ext_summary[ext]["total_size"] += r["size"]

    # Add human-readable sizes
    for v in cat_summary.values():
        v["total_size_human"] = human_size(v["total_size"])
    for v in subcat_summary.values():
        v["total_size_human"] = human_size(v["total_size"])
    for v in ext_summary.values():
        v["total_size_human"] = human_size(v["total_size"])

    return {
        "categories": dict(cat_summary),
        "subcategories": dict(subcat_summary),
        "extensions": dict(sorted(ext_summary.items(), key=lambda x: x[1]["total_size"], reverse=True)[:20]),
        "total_files": len(results),
        "total_size": sum(r["size"] for r in results),
        "total_size_human": human_size(sum(r["size"] for r in results)),
    }


# ─────────────────────────────────────────────
# Routes
# ─────────────────────────────────────────────
@app.route("/")
def index():
    return render_template("index.html")


@app.route("/api/scan", methods=["POST"])
def start_scan():
    """Start a background scan."""
    if SCAN_STATE["status"] == "scanning":
        return jsonify({"error": "Scan already in progress"}), 409

    data = request.json or {}
    scan_path = data.get("path", SCAN_STATE.get("scan_path", "/"))
    min_size_mb = int(data.get("min_size_mb", SCAN_STATE.get("min_size_mb", 100)))

    thread = threading.Thread(target=scan_files, args=(scan_path, min_size_mb), daemon=True)
    thread.start()

    return jsonify({"status": "started", "path": scan_path, "min_size_mb": min_size_mb})


@app.route("/api/status")
def scan_status():
    """Poll scan status."""
    return jsonify({
        "status": SCAN_STATE["status"],
        "progress": SCAN_STATE["progress"],
        "total_scanned": SCAN_STATE["total_scanned"],
        "result_count": len(SCAN_STATE["results"]),
    })


@app.route("/api/results")
def scan_results():
    """Get full scan results."""
    top_n = int(request.args.get("top", 0))
    category = request.args.get("category", "")
    subcategory = request.args.get("subcategory", "")
    sort_by = request.args.get("sort", "size")
    order = request.args.get("order", "desc")
    min_age_days = int(request.args.get("min_age_days", 0))

    results = SCAN_STATE["results"][:]

    # Filter by category
    if category:
        results = [r for r in results if r["category"] == category]

    if subcategory:
        results = [r for r in results if r["subcategory"] == subcategory]

    # Filter by age
    if min_age_days > 0:
        cutoff = time.time() - (min_age_days * 86400)
        results = [r for r in results if r["modified"] < cutoff]

    # Sort
    if sort_by == "modified":
        results.sort(key=lambda x: x["modified"], reverse=(order == "desc"))
    elif sort_by == "name":
        results.sort(key=lambda x: x["filename"].lower(), reverse=(order == "desc"))
    elif sort_by == "category":
        results.sort(key=lambda x: x["category"], reverse=(order == "desc"))
    else:
        results.sort(key=lambda x: x["size"], reverse=(order == "desc"))

    # Top N
    if top_n > 0:
        results = results[:top_n]

    return jsonify({
        "results": results,
        "summary": SCAN_STATE["summary"],
        "disk_info": SCAN_STATE["disk_info"],
        "scan_path": SCAN_STATE["scan_path"],
        "min_size_mb": SCAN_STATE["min_size_mb"],
        "total_results": len(results),
    })


@app.route("/api/delete", methods=["POST"])
def delete_files():
    """Delete selected files — moves to Trash on macOS."""
    data = request.json or {}
    file_paths = data.get("files", [])

    if not file_paths:
        return jsonify({"error": "No files specified"}), 400

    results = []
    total_freed = 0

    for fp in file_paths:
        if not os.path.exists(fp):
            results.append({"path": fp, "status": "not_found"})
            continue

        try:
            file_size = os.path.getsize(fp)

            # Try macOS Trash first via osascript
            try:
                escaped = fp.replace('"', '\\"')
                subprocess.run(
                    ["osascript", "-e", f'tell application "Finder" to delete POSIX file "{escaped}"'],
                    capture_output=True, timeout=10, check=True
                )
                results.append({"path": fp, "status": "trashed", "size": file_size, "size_human": human_size(file_size)})
                total_freed += file_size
            except (subprocess.CalledProcessError, subprocess.TimeoutExpired, FileNotFoundError):
                # Fallback: move to ~/.Trash manually
                trash_path = os.path.join(HOME, ".Trash", os.path.basename(fp))
                # Handle name collisions
                if os.path.exists(trash_path):
                    base, ext = os.path.splitext(os.path.basename(fp))
                    trash_path = os.path.join(HOME, ".Trash", f"{base}_{int(time.time())}{ext}")
                shutil.move(fp, trash_path)
                results.append({"path": fp, "status": "trashed", "size": file_size, "size_human": human_size(file_size)})
                total_freed += file_size

            # Remove from scan results
            SCAN_STATE["results"] = [r for r in SCAN_STATE["results"] if r["path"] != fp]
            SCAN_STATE["deleted_files"].append(fp)

        except PermissionError:
            results.append({"path": fp, "status": "permission_denied"})
        except Exception as e:
            results.append({"path": fp, "status": "error", "error": str(e)})

    # Rebuild summary
    if SCAN_STATE["results"]:
        SCAN_STATE["summary"] = _build_summary(SCAN_STATE["results"])

    return jsonify({
        "results": results,
        "total_freed": total_freed,
        "total_freed_human": human_size(total_freed),
        "remaining_files": len(SCAN_STATE["results"]),
    })


@app.route("/api/reveal", methods=["POST"])
def reveal_in_finder():
    """Open the file's parent folder in Finder."""
    data = request.json or {}
    fp = data.get("path", "")
    if fp and os.path.exists(fp):
        subprocess.run(["open", "-R", fp], capture_output=True)
        return jsonify({"status": "revealed"})
    return jsonify({"error": "File not found"}), 404


# ─────────────────────────────────────────────
# Main
# ─────────────────────────────────────────────
if __name__ == "__main__":
    parser = argparse.ArgumentParser(description="Mac Disk Scanner — Web UI")
    parser.add_argument("--port", type=int, default=8080, help="Port (default: 8080)")
    parser.add_argument("--min-size", type=int, default=100, help="Minimum file size in MB (default: 100)")
    parser.add_argument("--path", type=str, default="/", help="Scan path (default: /)")
    parser.add_argument("--auto-scan", action="store_true", help="Auto-start scan on launch")
    args = parser.parse_args()

    SCAN_STATE["min_size_mb"] = args.min_size
    SCAN_STATE["scan_path"] = args.path

    if args.auto_scan:
        thread = threading.Thread(target=scan_files, args=(args.path, args.min_size), daemon=True)
        thread.start()

    print(f"\n{'='*60}")
    print(f"  🔍 Mac Disk Scanner — Web UI")
    print(f"  Open: http://localhost:{args.port}")
    print(f"  Scan path: {args.path}")
    print(f"  Min file size: {args.min_size}MB")
    print(f"{'='*60}\n")

    app.run(host="127.0.0.1", port=args.port, debug=False)
