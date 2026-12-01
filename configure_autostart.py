#!/usr/bin/env python3
"""Legacy helper: use the same native macOS login item as the app menu."""
from pathlib import Path
import argparse
import os
import subprocess

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--remove', action='store_true')
args = parser.parse_args()
apps = [Path('/Applications/Codex Touch Bar.app'), Path.home() / 'Applications/Codex Touch Bar.app']
binary = next((a / 'Contents/MacOS/CodexTouchBar' for a in apps if (a / 'Contents/MacOS/CodexTouchBar').exists()), None)
if not binary:
    parser.error('Install the app into Applications first')
# Upgrade from the original development-only LaunchAgent without leaving two startup paths.
legacy = Path.home() / 'Library/LaunchAgents/local.codex.touchbar.plist'
if legacy.exists():
    subprocess.run(['launchctl', 'bootout', f'gui/{os.getuid()}/local.codex.touchbar'], capture_output=True)
    legacy.unlink()
subprocess.run([str(binary), '--disable-login' if args.remove else '--enable-login'], check=True)
