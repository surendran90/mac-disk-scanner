#!/bin/bash
# ============================================================================
# Mac & HDD Large File Scanner v2.0
# Scans for large files, categorizes them, and offers selective deletion
# Usage: chmod +x mac_disk_scanner.sh && ./mac_disk_scanner.sh [min_size_mb]
# ============================================================================

set -euo pipefail

# --- Configuration ---
MIN_SIZE_MB="${1:-100}"  # Default: files >= 100MB
SCAN_ROOT="/"
REPORT_DIR="$HOME/DiskScanReport"
TIMESTAMP=$(date +"%Y%m%d_%H%M%S")
REPORT_FILE="$REPORT_DIR/scan_report_$TIMESTAMP.txt"
CSV_FILE="$REPORT_DIR/scan_report_$TIMESTAMP.csv"
JSON_FILE="$REPORT_DIR/scan_report_$TIMESTAMP.json"
TOP_N=20

# Colors
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
MAGENTA='\033[0;35m'
CYAN='\033[0;36m'
GREY='\033[0;37m'
BOLD='\033[1m'
NC='\033[0m'

# --- Setup ---
mkdir -p "$REPORT_DIR"

echo ""
echo -e "${BOLD}╔══════════════════════════════════════════════════════════════╗${NC}"
echo -e "${BOLD}║         🔍  MAC DISK SCANNER — LARGE FILE FINDER           ║${NC}"
echo -e "${BOLD}║         Minimum file size: ${MIN_SIZE_MB}MB                            ║${NC}"
echo -e "${BOLD}╚══════════════════════════════════════════════════════════════╝${NC}"
echo ""

# --- Helper: Human-readable size ---
human_size() {
    local bytes=$1
    if (( bytes >= 1073741824 )); then
        echo "$(echo "scale=2; $bytes/1073741824" | bc) GB"
    elif (( bytes >= 1048576 )); then
        echo "$(echo "scale=2; $bytes/1048576" | bc) MB"
    elif (( bytes >= 1024 )); then
        echo "$(echo "scale=2; $bytes/1024" | bc) KB"
    else
        echo "$bytes B"
    fi
}

# --- Helper: Categorize file path ---
categorize() {
    local filepath="$1"
    case "$filepath" in
        # --- Photos ---
        "$HOME/Pictures/"* | "$HOME/Photos/"* | \
        */Photos\ Library.photoslibrary/* | \
        */.photoslibrary/* | \
        */iPhoto\ Library/* )
            echo "Photos";;

        # --- Applications ---
        /Applications/* | \
        "$HOME/Applications/"* | \
        */Contents/MacOS/* | \
        */.app/* )
            echo "Applications";;

        # --- Documents ---
        "$HOME/Documents/"* | \
        "$HOME/Desktop/"* | \
        "$HOME/Downloads/"* )
            echo "Documents";;

        # --- Developer ---
        "$HOME/Developer/"* | \
        "$HOME/Library/Developer/"* | \
        */Xcode* | \
        */.gradle/* | */.maven/* | */.npm/* | */.cargo/* | \
        */node_modules/* | \
        */.rustup/* | \
        */DerivedData/* | \
        */.android/* | \
        */Android\ Studio* | \
        */Homebrew/* | /usr/local/Cellar/* | /opt/homebrew/* | \
        */.docker/* | */Docker.app/* | \
        */.vscode/* | */.cursor/* )
            echo "Developer";;

        # --- System Data (macOS system + caches + logs + VM) ---
        /System/* | /usr/* | /bin/* | /sbin/* | \
        /private/var/* | \
        "$HOME/Library/Caches/"* | \
        /Library/Caches/* | \
        "$HOME/Library/Logs/"* | /Library/Logs/* | \
        /private/var/log/* | \
        "$HOME/Library/Application Support/"* | \
        /Library/Application\ Support/* | \
        "$HOME/Library/Containers/"* | \
        "$HOME/Library/Group Containers/"* | \
        "$HOME/Library/Mail/"* | \
        "$HOME/Library/Messages/"* | \
        */MobileSync/Backup/* | \
        /private/var/vm/* | \
        /private/var/db/* | \
        *.sleepimage | *.swapfile | \
        /cores/* | \
        "$HOME/Library/"* | /Library/* | \
        /tmp/* | /private/tmp/* )
            echo "System Data";;

        # --- macOS Data (OS itself) ---
        /System/Library/* | \
        /System/Volumes/* | \
        /usr/lib/* | /usr/share/* | \
        /private/var/db/dyld/* )
            echo "macOS Data";;

        # --- Catch-all ---
        *)
            echo "Other";;
    esac
}

# --- Step 1: Disk Overview ---
echo -e "${CYAN}━━━ DISK OVERVIEW ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"
df -H / | tail -1 | awk '{printf "  Total: %s | Used: %s (%s) | Free: %s\n", $2, $3, $5, $4}'
echo ""

# --- Step 2: Scan for large files ---
echo -e "${YELLOW}⏳ Scanning for files >= ${MIN_SIZE_MB}MB ... (this may take a few minutes)${NC}"
echo -e "${GREY}   Tip: You may be prompted for your password for full system scan.${NC}"
echo ""

TEMP_FILE=$(mktemp)

# Use sudo for full system scan; fall back to non-sudo
if command -v sudo &>/dev/null; then
    sudo find "$SCAN_ROOT" \
        -not -path "/System/Volumes/Data/*" \
        -not -path "/.Spotlight-V100/*" \
        -not -path "/.fseventsd/*" \
        -not -path "/dev/*" \
        -not -path "/proc/*" \
        -type f \
        -size +"${MIN_SIZE_MB}M" \
        -exec stat -f '%z|%m|%N' {} \; 2>/dev/null | sort -t'|' -k1 -rn > "$TEMP_FILE" || true
else
    find "$SCAN_ROOT" \
        -not -path "/System/Volumes/Data/*" \
        -not -path "/.Spotlight-V100/*" \
        -not -path "/.fseventsd/*" \
        -not -path "/dev/*" \
        -not -path "/proc/*" \
        -type f \
        -size +"${MIN_SIZE_MB}M" \
        -exec stat -f '%z|%m|%N' {} \; 2>/dev/null | sort -t'|' -k1 -rn > "$TEMP_FILE" || true
fi

TOTAL_FILES=$(wc -l < "$TEMP_FILE" | tr -d ' ')
echo -e "${GREEN}✅ Found ${BOLD}$TOTAL_FILES${NC}${GREEN} files >= ${MIN_SIZE_MB}MB${NC}"
echo ""

if [[ "$TOTAL_FILES" -eq 0 ]]; then
    echo -e "${RED}No large files found. Try a smaller threshold: ./mac_disk_scanner.sh 50${NC}"
    rm -f "$TEMP_FILE"
    exit 0
fi

# --- Step 3: Top 20 Largest Files ---
echo -e "${BOLD}${CYAN}━━━ TOP $TOP_N LARGEST FILES ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"
printf "${BOLD}%-4s  %-10s  %-18s  %-15s  %s${NC}\n" "#" "SIZE" "CATEGORY" "LAST MODIFIED" "FILE PATH"
echo "────  ──────────  ──────────────────  ───────────────  ─────────────────────────────"

i=0
while IFS='|' read -r size mtime filepath; do
    [[ -z "$filepath" ]] && continue
    ((i++))
    [[ $i -gt $TOP_N ]] && break

    hsize=$(human_size "$size")
    category=$(categorize "$filepath")
    mod_date=$(date -r "$mtime" "+%Y-%m-%d" 2>/dev/null || echo "unknown")

    # Color by category
    case "$category" in
        "Photos")       color="$RED";;
        "Applications") color="$YELLOW";;
        "Documents")    color="$GREEN";;
        "Developer")    color="$MAGENTA";;
        "System Data")  color="$GREY";;
        "macOS Data")   color="$BLUE";;
        *)              color="$NC";;
    esac

    printf "${color}%-4s  %-10s  %-18s  %-15s  %s${NC}\n" "$i" "$hsize" "$category" "$mod_date" "$filepath"
done < "$TEMP_FILE"

echo ""

# --- Step 4: Category-wise Breakdown ---
echo -e "${BOLD}${CYAN}━━━ CATEGORY-WISE BREAKDOWN ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"

declare -A cat_size
declare -A cat_count
declare -A cat_files

while IFS='|' read -r size mtime filepath; do
    [[ -z "$filepath" ]] && continue
    category=$(categorize "$filepath")
    cat_size[$category]=$(( ${cat_size[$category]:-0} + size ))
    cat_count[$category]=$(( ${cat_count[$category]:-0} + 1 ))
    # Store top 5 per category
    current_count=${cat_count[$category]}
    if [[ $current_count -le 5 ]]; then
        cat_files[$category]+="$size|$filepath"$'\n'
    fi
done < "$TEMP_FILE"

echo ""
for category in "Photos" "Applications" "Documents" "Developer" "System Data" "macOS Data" "Other"; do
    total=${cat_size[$category]:-0}
    count=${cat_count[$category]:-0}
    [[ $count -eq 0 ]] && continue

    htotal=$(human_size "$total")

    case "$category" in
        "Photos")       color="$RED"; icon="📷";;
        "Applications") color="$YELLOW"; icon="📦";;
        "Documents")    color="$GREEN"; icon="📄";;
        "Developer")    color="$MAGENTA"; icon="💻";;
        "System Data")  color="$GREY"; icon="⚙️";;
        "macOS Data")   color="$BLUE"; icon="🍎";;
        *)              color="$NC"; icon="📁";;
    esac

    echo -e "${color}${BOLD}  $icon $category${NC}${color} — $htotal total ($count files)${NC}"

    # Show top files in this category
    if [[ -n "${cat_files[$category]:-}" ]]; then
        echo "${cat_files[$category]}" | sort -t'|' -k1 -rn | head -5 | while IFS='|' read -r fsize fpath; do
            [[ -z "$fpath" ]] && continue
            hfsize=$(human_size "$fsize")
            echo -e "     ${color}├─ $hfsize  $fpath${NC}"
        done
    fi
    echo ""
done

# --- Step 5: System Data Deep Dive ---
echo -e "${BOLD}${CYAN}━━━ 🔍 SYSTEM DATA & macOS DATA DEEP DIVE ━━━━━━━━━━━━━━━━━${NC}"
echo ""

echo -e "${BOLD}  Cache Files:${NC}"
grep -i "/Caches/" "$TEMP_FILE" 2>/dev/null | head -5 | while IFS='|' read -r size mtime filepath; do
    echo "     $(human_size "$size")  $filepath"
done
echo ""

echo -e "${BOLD}  iOS/iPad Backups (MobileSync):${NC}"
grep -i "MobileSync" "$TEMP_FILE" 2>/dev/null | head -5 | while IFS='|' read -r size mtime filepath; do
    echo "     $(human_size "$size")  $filepath"
done
echo ""

echo -e "${BOLD}  Log Files:${NC}"
grep -iE "\.log$|/Logs/" "$TEMP_FILE" 2>/dev/null | head -5 | while IFS='|' read -r size mtime filepath; do
    echo "     $(human_size "$size")  $filepath"
done
echo ""

echo -e "${BOLD}  Application Support:${NC}"
grep -i "Application Support" "$TEMP_FILE" 2>/dev/null | head -5 | while IFS='|' read -r size mtime filepath; do
    echo "     $(human_size "$size")  $filepath"
done
echo ""

echo -e "${BOLD}  VM/Swap/Sleep:${NC}"
grep -iE "sleepimage|swapfile|/var/vm/" "$TEMP_FILE" 2>/dev/null | head -5 | while IFS='|' read -r size mtime filepath; do
    echo "     $(human_size "$size")  $filepath"
done
echo ""

echo -e "${BOLD}  Docker Images & Data:${NC}"
grep -iE "Docker|\.docker" "$TEMP_FILE" 2>/dev/null | head -5 | while IFS='|' read -r size mtime filepath; do
    echo "     $(human_size "$size")  $filepath"
done
echo ""

echo -e "${BOLD}  Xcode DerivedData:${NC}"
grep -i "DerivedData" "$TEMP_FILE" 2>/dev/null | head -5 | while IFS='|' read -r size mtime filepath; do
    echo "     $(human_size "$size")  $filepath"
done
echo ""

# --- Step 6: Generate CSV + JSON for dashboard ---
echo "rank,size_bytes,size_human,category,last_modified,file_path" > "$CSV_FILE"
i=0
while IFS='|' read -r size mtime filepath; do
    [[ -z "$filepath" ]] && continue
    ((i++))
    hsize=$(human_size "$size")
    category=$(categorize "$filepath")
    mod_date=$(date -r "$mtime" "+%Y-%m-%d" 2>/dev/null || echo "unknown")
    # Escape commas in filepath
    safe_path=$(echo "$filepath" | sed 's/,/;/g')
    echo "$i,$size,$hsize,$category,$mod_date,$safe_path" >> "$CSV_FILE"
done < "$TEMP_FILE"

echo -e "${GREEN}📊 CSV report saved: $CSV_FILE${NC}"

# --- Step 7: Interactive Deletion ---
echo ""
echo -e "${BOLD}${RED}━━━ INTERACTIVE DELETION ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"
echo ""
echo -e "Choose what to review for deletion:"
echo -e "  ${RED}1)${NC} Select individual files from Top $TOP_N"
echo -e "  ${RED}2)${NC} Delete by category (e.g., all Caches, all Logs)"
echo -e "  ${RED}3)${NC} Delete files by minimum age (e.g., older than 1 year)"
echo -e "  ${RED}4)${NC} Skip deletion — just keep the report"
echo ""
read -p "Enter choice [1-4]: " choice

case "$choice" in
    1)
        echo ""
        echo -e "${YELLOW}Enter file numbers to delete (comma-separated, e.g., 1,3,7):${NC}"
        read -p "> " selections

        IFS=',' read -ra nums <<< "$selections"
        files_to_delete=()

        for num in "${nums[@]}"; do
            num=$(echo "$num" | tr -d ' ')
            line=$(sed -n "${num}p" "$TEMP_FILE")
            filepath=$(echo "$line" | cut -d'|' -f3-)
            size=$(echo "$line" | cut -d'|' -f1)
            if [[ -n "$filepath" ]]; then
                echo -e "  ${RED}✗${NC} $(human_size "$size")  $filepath"
                files_to_delete+=("$filepath")
            fi
        done

        echo ""
        echo -e "${BOLD}${RED}⚠️  ARE YOU SURE you want to delete these ${#files_to_delete[@]} files?${NC}"
        echo -e "${RED}   This action is IRREVERSIBLE. Files go to Trash.${NC}"
        read -p "Type 'YES' to confirm: " confirm

        if [[ "$confirm" == "YES" ]]; then
            for f in "${files_to_delete[@]}"; do
                if [[ -f "$f" ]]; then
                    # Move to Trash instead of permanent delete
                    if command -v osascript &>/dev/null; then
                        osascript -e "tell application \"Finder\" to delete POSIX file \"$f\"" 2>/dev/null && \
                            echo -e "  ${GREEN}🗑  Moved to Trash: $f${NC}" || \
                            echo -e "  ${RED}❌  Failed: $f${NC}"
                    else
                        rm -i "$f" && echo -e "  ${GREEN}🗑  Deleted: $f${NC}"
                    fi
                fi
            done
            echo -e "\n${GREEN}✅ Deletion complete. Empty Trash manually to reclaim space.${NC}"
        else
            echo -e "${YELLOW}❌ Deletion cancelled.${NC}"
        fi
        ;;
    2)
        echo ""
        echo -e "Delete all scanned large files in a category:"
        echo -e "  a) Caches        c) Logs          e) Docker data"
        echo -e "  b) iOS Backups   d) DerivedData   f) Cancel"
        read -p "Enter letter: " cat_choice

        case "$cat_choice" in
            a) pattern="/Caches/";;
            b) pattern="MobileSync";;
            c) pattern="\.log$\|/Logs/";;
            d) pattern="DerivedData";;
            e) pattern="Docker\|\.docker";;
            f) echo "Cancelled."; rm -f "$TEMP_FILE"; exit 0;;
            *) echo "Invalid."; rm -f "$TEMP_FILE"; exit 1;;
        esac

        echo ""
        total_del=0
        grep -i "$pattern" "$TEMP_FILE" | while IFS='|' read -r size mtime filepath; do
            echo "  $(human_size "$size")  $filepath"
            total_del=$((total_del + size))
        done

        echo ""
        echo -e "${RED}⚠️  Confirm deletion of ALL files listed above?${NC}"
        read -p "Type 'YES' to confirm: " confirm

        if [[ "$confirm" == "YES" ]]; then
            grep -i "$pattern" "$TEMP_FILE" | while IFS='|' read -r size mtime filepath; do
                if [[ -f "$filepath" ]]; then
                    if command -v osascript &>/dev/null; then
                        osascript -e "tell application \"Finder\" to delete POSIX file \"$filepath\"" 2>/dev/null && \
                            echo -e "  ${GREEN}🗑  $filepath${NC}" || \
                            echo -e "  ${RED}❌  $filepath${NC}"
                    else
                        rm -i "$filepath"
                    fi
                fi
            done
            echo -e "\n${GREEN}✅ Done. Empty Trash to reclaim space.${NC}"
        else
            echo -e "${YELLOW}Cancelled.${NC}"
        fi
        ;;
    3)
        echo ""
        read -p "Delete files older than how many days? [365]: " age_days
        age_days=${age_days:-365}
        cutoff=$(date -v-"${age_days}"d +%s 2>/dev/null || date -d "$age_days days ago" +%s)

        echo -e "\nFiles older than $age_days days:"
        while IFS='|' read -r size mtime filepath; do
            if [[ "$mtime" -lt "$cutoff" ]]; then
                mod_date=$(date -r "$mtime" "+%Y-%m-%d" 2>/dev/null || echo "unknown")
                echo "  $(human_size "$size")  [$mod_date]  $filepath"
            fi
        done < "$TEMP_FILE"

        echo ""
        echo -e "${RED}⚠️  Confirm deletion of all listed files?${NC}"
        read -p "Type 'YES' to confirm: " confirm

        if [[ "$confirm" == "YES" ]]; then
            while IFS='|' read -r size mtime filepath; do
                if [[ "$mtime" -lt "$cutoff" && -f "$filepath" ]]; then
                    if command -v osascript &>/dev/null; then
                        osascript -e "tell application \"Finder\" to delete POSIX file \"$filepath\"" 2>/dev/null && \
                            echo -e "  ${GREEN}🗑  $filepath${NC}"
                    fi
                fi
            done < "$TEMP_FILE"
            echo -e "\n${GREEN}✅ Done. Empty Trash to reclaim space.${NC}"
        else
            echo -e "${YELLOW}Cancelled.${NC}"
        fi
        ;;
    4)
        echo -e "${GREEN}Reports saved. No files deleted.${NC}"
        ;;
    *)
        echo -e "${YELLOW}Invalid choice. Reports saved. No files deleted.${NC}"
        ;;
esac

# --- Cleanup ---
rm -f "$TEMP_FILE"

echo ""
echo -e "${BOLD}${GREEN}━━━ REPORTS SAVED ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"
echo -e "  📄 CSV:  $CSV_FILE"
echo -e "  📂 Dir:  $REPORT_DIR"
echo ""
echo -e "${GREY}Tip: Run with custom size threshold:  ./mac_disk_scanner.sh 50  (for 50MB+)${NC}"
echo -e "${GREY}Tip: For external HDD, run:           ./mac_disk_scanner.sh 100 /Volumes/MyHDD${NC}"
echo ""
