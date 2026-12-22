#!/usr/bin/env bash

# Fail fast: error on any failure, unset variable, or broken pipe
set -euo pipefail
###############################################################################
# Script Name: auto-update-brew.sh
# Description: 🤖 Auto-Updater Basic - Keeps Homebrew updated with text notifications
# Author: DJCastle
# Version: 4.1.1
# Created: 2025-01-11
# Updated: 2026-09-30
#
# LICENSE: Free to use, modify, and distribute
#
# DISCLAIMER: This script is provided "AS IS" without warranty of any kind.
# Use at your own risk. The author is not responsible for any damage, data loss,
# or other issues that may occur from using this script. Always backup your
# system before running system modification scripts.
###############################################################################
#
# PURPOSE:
# Automatically update Homebrew and installed applications with smart conditions
# and text message notifications for status updates.
#
# CONDITIONS FOR EXECUTION:
#   - Must be connected to "YourWiFiNetwork" WiFi network
#   - Must be plugged into power (not on battery)
#   - Runs in background with notifications
#
# FEATURES:
#   - Updates Homebrew itself
#   - Updates all installed packages and casks
#   - Sends text message notifications via iMessage
#   - Comprehensive logging for troubleshooting
#   - Safe to run multiple times
#   - Intelligent condition checking
#
# HOW TO RUN IN TERMINAL:
# 1. Open Terminal application (Applications > Utilities > Terminal)
# 2. Navigate to script directory: cd /path/to/homeBrewScripts
# 3. Make script executable: chmod +x auto-update-brew.sh
# 4. Preview first: ./auto-update-brew.sh --dry-run
# 5. Run the script: ./auto-update-brew.sh
# Note: Use setup-auto-update.sh for scheduling automatic runs
#
# OPTIONS:
#   --dry-run, --check   Check conditions and list outdated packages without
#                        upgrading anything or sending notifications
#   --help, -h           Show usage and exit
#
# REQUIREMENTS:
#   - Homebrew must be installed
#   - macOS with administrator privileges
#   - iMessage configured for text notifications
#   - Connected to "YourWiFiNetwork" WiFi
#   - Device plugged into power
#
# CONFIGURATION:
# Edit the PHONE_NUMBER variable below to set your notification number
#
# LOG FILE:
#   All operations are logged to: ~/Library/Logs/AutoUpdateBrew.log
###############################################################################

LOG="$HOME/Library/Logs/AutoUpdateBrew.log"

# Parse options
DRY_RUN=false
for arg in "$@"; do
    case "$arg" in
        --dry-run|--check)
            DRY_RUN=true
            ;;
        --help|-h)
            echo "Usage: ./auto-update-brew.sh [--dry-run] [--help]"
            echo ""
            echo "Options:"
            echo "  --dry-run, --check   Check conditions and list outdated packages without"
            echo "                       upgrading anything or sending notifications"
            echo "  --help, -h           Show this help and exit"
            exit 0
            ;;
        *)
            echo "Unknown option: $arg (try --help)" >&2
            exit 1
            ;;
    esac
done

# In dry-run mode, touch nothing — not even the log file
if [[ "$DRY_RUN" == "true" ]]; then
    LOG="/dev/null"
else
    echo "Starting Auto Update Brew at $(date)" >> "$LOG"
fi

# Configuration
WIFI_NETWORK="YourWiFiNetwork"
PHONE_NUMBER="+1234567890"  # Replace with your actual phone number (format: +1234567890)
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

# Function to print colored output
print_status() {
    echo -e "${BLUE}[INFO]${NC} $1" | tee -a "$LOG"
}

print_success() {
    echo -e "${GREEN}[SUCCESS]${NC} $1" | tee -a "$LOG"
}

print_warning() {
    echo -e "${YELLOW}[WARNING]${NC} $1" | tee -a "$LOG"
}

print_error() {
    echo -e "${RED}[ERROR]${NC} $1" | tee -a "$LOG"
}

# Function to send text message
send_text_message() {
    local message="$1"

    # Never send anything in dry-run mode
    if [[ "$DRY_RUN" == "true" ]]; then
        print_status "[DRY-RUN] Would send text to $PHONE_NUMBER: $message"
        return 0
    fi

    # Never message the shipped placeholder: an unedited script would text a
    # number that may belong to a stranger on every scheduled run.
    if [[ -z "$PHONE_NUMBER" || "$PHONE_NUMBER" == "+1234567890" ]]; then
        print_warning "Text not sent: PHONE_NUMBER is still the placeholder. Notifications are not set up yet."
        return 0
    fi

    # Check if iMessage is available
    if ! command -v osascript &> /dev/null; then
        print_error "AppleScript not available for text messaging"
        return 1
    fi
    
    # Send message using AppleScript. Pass phone number and message body as
    # osascript argv (read by AppleScript's `on run argv`) instead of
    # interpolating them into the heredoc — `$message` is built from brew
    # output and could contain quotes or other AppleScript metacharacters
    # that would otherwise break or alter the script.
    # Test the command directly rather than checking $? afterwards.
    #
    # Under `set -euo pipefail` a bare `osascript` that fails aborts the whole
    # script immediately, so the else branch below was unreachable and a
    # notification problem (Messages not signed in, Automation permission
    # denied) killed the entire update run after it had already upgraded
    # packages but before it logged a summary. Running unattended from launchd,
    # that failed invisibly.
    if osascript - "$PHONE_NUMBER" "$message" <<'EOF'
on run argv
    set phoneNumber to item 1 of argv
    set theMessage to item 2 of argv
    tell application "Messages"
        send theMessage to buddy phoneNumber of (service 1 whose service type is iMessage)
    end tell
end run
EOF
    then
        print_success "Text message sent successfully"
        return 0
    else
        print_error "Failed to send text message (is Messages signed in, and is Terminal allowed to control it in System Settings > Privacy & Security > Automation?)"
        return 1
    fi
}

# Find the Wi-Fi interface instead of assuming en0.
#
# en0 is Wi-Fi on laptops, but on desktop Macs (mini, Studio, Pro) en0 is
# usually Ethernet and Wi-Fi is en1 or later. Asking networksetup about a
# non-Wi-Fi interface exits 10, which was being swallowed — so the Wi-Fi check
# silently never matched and scheduled updates skipped every run with
# "not connected to <network>".
#
# Honours NETWORK_INTERFACE from the config if it is set.
get_wifi_interface() {
    if [[ -n "${NETWORK_INTERFACE:-}" ]]; then
        printf '%s\n' "$NETWORK_INTERFACE"
        return 0
    fi
    networksetup -listallhardwareports 2>/dev/null \
        | awk '/Hardware Port: Wi-Fi/{getline; print $2; exit}'
}

# Function to check WiFi network
check_wifi_network() {
    # Split the assignment so a failure is visible, with `|| true` because an
    # absent or switched-off Wi-Fi interface is a normal state to degrade from,
    # not a reason to abort the run.
    local wifi_if current_network
    wifi_if="$(get_wifi_interface || true)"
    if [[ -z "$wifi_if" ]]; then
        print_warning "No Wi-Fi interface found on this Mac; cannot check the network."
        return 1
    fi
    current_network="$(networksetup -getairportnetwork "$wifi_if" 2>/dev/null | awk -F': ' '{print $2}' || true)"
    
    if [[ "$current_network" == "$WIFI_NETWORK" ]]; then
        print_success "Connected to $WIFI_NETWORK WiFi"
        return 0
    else
        print_warning "Not connected to $WIFI_NETWORK WiFi (current: $current_network)"
        return 1
    fi
}

# Function to check if plugged into power
check_power_status() {
    # Assigned separately with `|| true`: a grep that matches nothing would
    # otherwise fail the pipeline under `set -o pipefail`. This only works today
    # because `local` happens to swallow the exit code — do not rely on that.
    local power_status
    power_status=$(pmset -g ps | grep -E "AC Power|Battery Power" || true)
    
    if echo "$power_status" | grep -q "AC Power"; then
        print_success "Device is plugged into power"
        return 0
    else
        print_warning "Device is running on battery power"
        return 1
    fi
}

# Function to check if Homebrew is installed
check_homebrew() {
    if ! command -v brew &> /dev/null; then
        print_error "Homebrew is not installed. Please run ./brew-setup.sh first."
        return 1
    fi
    return 0
}

# Function to perform Homebrew updates
perform_updates() {
    local update_summary=""
    local errors=""
    local success_count=0
    local error_count=0
    
    print_status "Starting Homebrew updates..."
    
    # Update Homebrew itself
    print_status "Updating Homebrew..."
    if brew update >> "$LOG" 2>&1; then
        update_summary+="✅ Homebrew updated\n"
        success_count=$((success_count+1))
    else
        errors+="❌ Homebrew update failed\n"
        error_count=$((error_count+1))
    fi
    
    # Upgrade all packages
    print_status "Upgrading all packages..."
    if brew upgrade >> "$LOG" 2>&1; then
        update_summary+="✅ All packages upgraded\n"
        success_count=$((success_count+1))
    else
        errors+="❌ Package upgrade failed\n"
        error_count=$((error_count+1))
    fi
    
    # Upgrade all casks
    print_status "Upgrading all applications..."
    if brew upgrade --cask >> "$LOG" 2>&1; then
        update_summary+="✅ All applications upgraded\n"
        success_count=$((success_count+1))
    else
        errors+="❌ Application upgrade failed\n"
        error_count=$((error_count+1))
    fi
    
    # Clean up old versions
    print_status "Cleaning up old versions..."
    if brew cleanup >> "$LOG" 2>&1; then
        update_summary+="✅ Cleanup completed\n"
        success_count=$((success_count+1))
    else
        errors+="❌ Cleanup failed\n"
        error_count=$((error_count+1))
    fi
    
    # Return summary
    echo "$update_summary"
    echo "$errors"
    echo "$success_count"
    echo "$error_count"
}

# Main execution
main() {
    print_status "Auto Update Brew started at $(date)"
    
    # Check prerequisites
    if ! check_homebrew; then
        send_text_message "❌ Auto Update Brew: Homebrew not installed"
        exit 1
    fi
    
    # Check WiFi network
    if ! check_wifi_network; then
        print_warning "Skipping update - not on $WIFI_NETWORK WiFi"
        send_text_message "⚠️ Auto Update Brew: Skipped - not on $WIFI_NETWORK WiFi"
        exit 0
    fi
    
    # Check power status
    if ! check_power_status; then
        print_warning "Skipping update - not plugged into power"
        send_text_message "⚠️ Auto Update Brew: Skipped - running on battery"
        exit 0
    fi
    
    # All conditions met, proceed with updates
    print_success "All conditions met. Proceeding with updates..."

    # Dry-run: show what a real run would do, then stop
    if [[ "$DRY_RUN" == "true" ]]; then
        print_status "[DRY-RUN] Would run: brew update, brew upgrade, brew upgrade --cask, brew cleanup"
        print_status "[DRY-RUN] Outdated packages a real run would upgrade:"
        brew outdated || true
        print_status "[DRY-RUN] Outdated casks a real run would upgrade:"
        brew outdated --cask || true
        print_success "Dry run complete — no changes were made and no notifications were sent."
        exit 0
    fi


    # Perform updates and capture results
    # These field extractions keep the `local x=$(...)` form on purpose. The
    # producer function always succeeds (it ends in `echo`), and head/tail on a
    # short in-memory string has nothing meaningful to fail at, so splitting the
    # assignments would only add SIGPIPE exposure under pipefail for no gain.
    local update_results=$(perform_updates)
    local update_summary=$(echo "$update_results" | head -4 | tr '\n' ' ')
    local errors=$(echo "$update_results" | tail -n +5 | head -4 | tr '\n' ' ')
    local success_count=$(echo "$update_results" | tail -n +9 | head -1)
    local error_count=$(echo "$update_results" | tail -n +10 | head -1)
    
    # Prepare notification message
    local message="🔄 Auto Update Brew completed at $(date '+%Y-%m-%d %H:%M')\n\n"
    message+="✅ Successful operations: $success_count\n"
    message+="❌ Errors: $error_count\n\n"
    
    if [[ "$error_count" -eq 0 ]]; then
        message+="🎉 All updates completed successfully!"
    else
        message+="⚠️ Some updates had issues. Check log for details."
    fi
    
    # Send notification
    send_text_message "$message"
    
    print_success "Auto Update Brew completed at $(date)"
    print_status "Check log file for details: $LOG"
}

# Run main function
main "$@" 