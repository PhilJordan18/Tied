#!/usr/bin/env python3
"""Checks the build values, makes the iPhone file, then checks the result. On a Mac only.

Usage: python3 tool/ci/ios_publication.py config/supabase.<name>.json
The only .ipa to upload is the one this command makes (decision record 0004,
#279). It uploads nothing. It names what it refuses, never the value.
"""
import datetime, json, os, pathlib, plistlib, re, shutil, subprocess, sys, tempfile

import web_publication
from android_publication import values_problems

ROOT = pathlib.Path(__file__).resolve().parents[2]
IDENTIFIER = 'dev.nexusvault.tied'
APP = 'Frameworks/App.framework/App'


def remove(root):
    """The .ipa folder and the archive, which Xcode can upload too. Nothing else."""
    for path in (root / 'build/ios/ipa', root / 'build/ios/archive/Runner.xcarchive'):
        if path.exists():
            shutil.rmtree(path)


def export_problems(root):
    """What would let `flutter build ipa` sign with another team, or upload by itself."""
    try:
        options = plistlib.loads((root / 'ios/ExportOptions.plist').read_bytes())
    except (OSError, ValueError, plistlib.InvalidFileException):
        options = None
    if not isinstance(options, dict):
        return None, ['ios/ExportOptions.plist: is missing or cannot be read. Nothing was signed']
    found = []
    team = str(options.get('teamID', ''))
    if not re.fullmatch('[A-Z0-9]{10}', team):
        found.append('ios/ExportOptions.plist: has no teamID')
    if options.get('method') not in ('app-store-connect', 'app-store'):
        found.append('ios/ExportOptions.plist: its method is not the App Store one')
    if options.get('destination', 'export') != 'export':
        found.append('ios/ExportOptions.plist: would upload the build')
    # The archive is signed with the team of the project, before the export reads the file above.
    project = (root / 'ios/Runner.xcodeproj/project.pbxproj').read_text(encoding='utf-8')
    if set(re.findall(r'DEVELOPMENT_TEAM.*= *"?(\w*)"?;', project)) != {team}:
        found.append('the Xcode project signs with another team than ios/ExportOptions.plist')
    return team, found


def content_problems(app, supabase_url):
    texts = {path.relative_to(app).as_posix(): path.read_bytes().decode('latin-1')
             for path in sorted(p for p in app.rglob('*') if p.is_file())}
    found = web_publication.content_problems(texts)
    if supabase_url not in texts.get(APP, ''):
        found.append('the app does not contain SUPABASE_URL')
    if plistlib.loads((app / 'Info.plist').read_bytes()).get('CFBundleIdentifier') != IDENTIFIER:
        found.append('the app does not have the identifier of Tied')
    return found


def read_plist(*command):
    """What an Apple tool shows, or an empty dictionary when it shows nothing."""
    shown = subprocess.run(command, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
    return plistlib.loads(shown.stdout) if shown.returncode == 0 and shown.stdout else {}


def signature_problems(app, team):
    found = []
    # The app and all it contains, signed with a certificate that Apple gave to this team.
    if subprocess.run(['codesign', '--verify', '--deep', '--strict', '-R=anchor apple generic and certificate leaf'
                       '[subject.OU] = "%s"' % team, str(app)], stderr=subprocess.DEVNULL).returncode != 0:
        found.append('the app is not signed by the team, or its signature is broken')
    profile = read_plist('security', 'cms', '-D', '-i', str(app / 'embedded.mobileprovision'))
    if not profile:
        return found + ['the app has no readable profile']
    if 'ProvisionedDevices' in profile or profile.get('ProvisionsAllDevices'):
        found.append('the profile is not for the App Store')
    # Apple writes this date in UTC, and plistlib reads it without a zone.
    now = datetime.datetime.now(datetime.timezone.utc).replace(tzinfo=None)
    if profile.get('ExpirationDate', now) <= now:
        found.append('the profile has expired')
    if profile.get('TeamIdentifier') != [team]:
        found.append('the profile is for another team')
    rights = read_plist('codesign', '-d', '--entitlements', '-', '--xml', str(app))
    for name, given in (('profile', profile.get('Entitlements', {})), ('signature', rights)):
        if given.get('application-identifier') != '%s.%s' % (team, IDENTIFIER):
            found.append('the %s is for another app' % name)
        if given.get('get-task-allow'):
            found.append('the %s allows debugging' % name)
    return found


def ipa_problems(root, supabase_url, team):
    # Flutter may end without an error when only the export failed.
    files = list((root / 'build/ios/ipa').glob('*.ipa'))
    if len(files) != 1:
        return ['there is not exactly one .ipa']
    with tempfile.TemporaryDirectory() as folder:
        subprocess.run(['ditto', '-x', '-k', str(files[0]), folder], check=True)
        apps = list(pathlib.Path(folder, 'Payload').glob('*.app'))
        if len(apps) != 1:
            return ['the .ipa does not hold exactly one app']
        return content_problems(apps[0], supabase_url) + signature_problems(apps[0], team)


def main(argv):
    if len(argv) != 1:
        print(__doc__, file=sys.stderr)
        return 2
    if sys.platform != 'darwin':
        return web_publication.refuse(['this command runs on a Mac only'])
    # First of all: whatever happens next, an earlier build is no longer there to upload.
    remove(ROOT)
    values_file = pathlib.Path(argv[0]).resolve()
    try:
        values = json.loads(values_file.read_text(encoding='utf-8'))
    except (OSError, ValueError):
        return web_publication.refuse(['the values file cannot be read as JSON'])
    team, found = export_problems(ROOT)
    found = values_problems(values) + found
    if found:
        return web_publication.refuse(found)

    found = ['the build or its checks did not finish']
    try:
        # Flutter turns these variables into Xcode settings: one could change the team.
        env = {name: value for name, value in os.environ.items() if not name.startswith('FLUTTER_XCODE_')}
        subprocess.run(['flutter', 'build', 'ipa', '--release', '--dart-define-from-file=%s' % values_file,
                        '--export-options-plist=%s' % (ROOT / 'ios/ExportOptions.plist')], cwd=ROOT, env=env, check=True)
        found = ipa_problems(ROOT, values['SUPABASE_URL'], team)
    finally:
        # Also when the build or a check fails halfway: only a checked build stays.
        if found:
            remove(ROOT)
    if found:
        return web_publication.refuse(found)
    print('Ready in build/ios/ipa. Nothing was uploaded.')
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:]))
