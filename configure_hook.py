#!/usr/bin/env python3
"""Legacy source-checkout helper. Installed apps configure hooks natively on first launch."""
import argparse
from pathlib import Path
import subprocess

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--remove', action='store_true')
parser.add_argument('--claude', action='store_true', help='Compatibility flag; both agents are configured together')
args = parser.parse_args()
apps = [app for app_name in ['ai-touchbar.app', 'Codex Touch Bar.app']
        for app in [Path('/Applications') / app_name, Path.home() / 'Applications' / app_name, Path(__file__).parent / 'build' / app_name]]
binary = next((a / 'Contents/MacOS/CodexTouchBar' for a in apps if (a / 'Contents/MacOS/CodexTouchBar').exists()), None)
if not binary:
    parser.error('Install the app first or run ./build.sh')
subprocess.run([str(binary), '--remove-hooks' if args.remove else '--install-hooks'], check=True)
