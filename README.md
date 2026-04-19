# 🔍 Mac Disk Scanner — Local Web App

A local Flask web app that scans your Mac (or external HDD) for large files, displays an interactive dashboard at `localhost:8080`, and lets you selectively delete files with confirmation.

![Dashboard](https://img.shields.io/badge/UI-Dark_Industrial-111318?style=flat-square) ![Flask](https://img.shields.io/badge/Flask-3.x-green?style=flat-square) ![macOS](https://img.shields.io/badge/macOS-10.15+-blue?style=flat-square)

---

## Quick Start

```bash
# 1. Install Flask (one-time)
pip3 install flask

# 2. Navigate to the app folder
cd mac-disk-scanner-webapp

# 3. Run
python3 app.py

# 4. Open browser
open http://localhost:8080
```

---

## Command Line Options

```bash
python3 app.py                          # Default: port 8080, scan /, min 100MB
python3 app.py --min-size 50            # Scan files >= 50MB
python3 app.py --path /Volumes/MyHDD    # Scan external HDD
python3 app.py --port 9090              # Custom port
python3 app.py --auto-scan              # Start scanning immediately on launch
python3 app.py --path /Volumes/Backup --min-size 200 --auto-scan
```

---

## Features

### Dashboard UI

- **Disk Bar** — visual storage breakdown matching macOS Storage panel (Photos, Applications, Documents, Developer, System Data, macOS Data)
- **Top 20 / All Files Table** — sortable by size, name, category, or date modified
- **Category Sidebar** — click any category to filter files instantly
- **System Deep Dive** — subcategory breakdown: Caches, iOS Backups, Logs, Docker, Xcode DerivedData, node_modules, Homebrew, etc.
- **Filter Chips** — toggle between All, Top 20, or files older than 1 year
- **Real-time scan progress** with polling

### Deletion

- **Select individual files** via checkbox or click the 🗑 icon
- **Bulk select** with Select All / Master checkbox
- **Confirmation modal** — shows every file and total size before deletion
- **Moves to Trash** (not permanent delete) — recoverable until you empty Trash
- **Reveal in Finder** — 📂 button opens the file's parent folder

### API Endpoints

| Endpoint | Method | Description |
|---|---|---|
| `/` | GET | Dashboard UI |
| `/api/scan` | POST | Start scan `{ "path": "/", "min_size_mb": 100 }` |
| `/api/status` | GET | Poll scan progress |
| `/api/results` | GET | Get results with filters: `?category=System Data&top=20&min_age_days=365` |
| `/api/delete` | POST | Delete files `{ "files": ["/path/to/file"] }` |
| `/api/reveal` | POST | Open in Finder `{ "path": "/path/to/file" }` |

---

## File Structure

```
mac-disk-scanner-webapp/
├── app.py                  # Flask backend (scanner + API + deletion)
├── templates/
│   └── index.html          # Single-page dashboard UI
└── README.md
```

Everything runs in a single `app.py` with no external dependencies beyond Flask. The HTML is a self-contained single file with embedded CSS and JS.

---

## Categories

Files are categorized to match the macOS Storage panel from System Settings:

| Category | Paths Matched |
|---|---|
| **Photos** | ~/Pictures, Photos Library (.photoslibrary) |
| **Applications** | /Applications, .app bundles |
| **Documents** | ~/Documents, ~/Desktop, ~/Downloads |
| **Developer** | Xcode, DerivedData, node_modules, .gradle, .cargo, .npm, Homebrew, Docker, VS Code |
| **System Data** | ~/Library/Caches, Logs, Application Support, iOS Backups, VM/Swap, Containers, Mail |
| **macOS Data** | /System/Library, /usr/lib, dyld caches |

---

## System Data Deep Dive

The app specifically surfaces these subcategories within System Data, which are typically the largest hidden space consumers:

| Subcategory | What It Is | Safe to Delete? |
|---|---|---|
| **Caches** | App & system caches | ✅ Rebuilt automatically |
| **iOS/iPad Backups** | MobileSync local backups | ✅ If using iCloud backup |
| **Log Files** | Old system & app logs | ✅ Old logs are safe |
| **Application Support** | App databases & state | ⚠️ Check per-app |
| **VM / Swap / Sleep** | sleepimage, swapfiles | ❌ Managed by macOS |
| **Docker** | Images, containers, volumes | ⚠️ Check if still needed |
| **Xcode DerivedData** | Build artifacts | ✅ Rebuilds on next build |
| **node_modules** | npm dependencies | ✅ `npm install` restores |
| **Homebrew** | Package cache | ✅ Run `brew cleanup` instead |
| **Rust Toolchain** | .cargo, .rustup | ⚠️ Large but needed for Rust dev |

---

## Scanning External Drives

```bash
# List available volumes
ls /Volumes/

# Scan external HDD
python3 app.py --path /Volumes/MyExternalDrive --min-size 100

# Scan USB drive with lower threshold
python3 app.py --path /Volumes/USB_STICK --min-size 25
```

---

## Troubleshooting

| Issue | Fix |
|---|---|
| `ModuleNotFoundError: flask` | Run `pip3 install flask` |
| Scan misses system files | Run with `sudo python3 app.py` for full access |
| Port already in use | Use `--port 9090` or kill the existing process |
| Deletion fails (permission denied) | Some system files are SIP-protected |
| Slow scan on large drives | Increase `--min-size` to 500 or 1000 |
| External drive not showing | Check it's mounted: `ls /Volumes/` |

---

## Requirements

- **macOS** 10.15+ (Catalina or later)
- **Python** 3.8+
- **Flask** (`pip3 install flask`)
- No other dependencies

---

## Security Note

This app runs **locally only** on `127.0.0.1` — it is not accessible from other machines on your network. The delete endpoint moves files to Trash, not permanent deletion. Always review the confirmation modal before deleting.
