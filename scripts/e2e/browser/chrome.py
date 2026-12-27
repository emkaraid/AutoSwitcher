"""Run against the installed app using a fresh Chrome profile and a local page."""
from pathlib import Path
import subprocess as sp
import tempfile
import time

base = Path(__file__).resolve().parent
with tempfile.TemporaryDirectory() as work:
    driver = Path(work) / 'input-test'
    sp.run(['swiftc', '-O', base.parent / 'Keyboard.swift', base / 'main.swift', '-o', driver], check=True)
    chrome = sp.Popen([
        '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome',
        '--user-data-dir=' + str(Path(work) / 'profile'), '--no-first-run',
        '--no-default-browser-check', '--disable-sync', '--disable-background-networking',
        '--disable-extensions', '--disable-component-update', '--disable-default-apps',
        '--force-renderer-accessibility', '--window-size=660,280',
        '--app=' + (base / 'fixture.html').as_uri(),
    ], stderr=sp.DEVNULL, stdout=sp.DEVNULL)
    try:
        time.sleep(4)
        sp.run([driver, str(chrome.pid)], check=True, timeout=100)
    finally:
        if chrome.poll() is None:
            chrome.terminate()
        chrome.wait(timeout=10)
