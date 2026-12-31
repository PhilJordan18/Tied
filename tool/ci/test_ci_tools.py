"""Unit tests for the CI scripts. Run: python3 -m unittest discover tool/ci"""
import base64, contextlib, datetime, io, json, os, pathlib, plistlib, struct, subprocess, sys, tempfile, unittest, zipfile
from unittest import mock
from xml.etree import ElementTree

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)

import android_publication, check_flutter_version, check_l10n, check_links, check_migrations, ci_ok, classify_changes, ios_publication, plugin_sets, redact, replay_failure, web_publication  # noqa: E402


def on(found):
    return sorted(name for name, value in found.items() if value)


class ClassifyChanges(unittest.TestCase):
    def test_each_category(self):
        cases = {
            'docs/product.md': ['docs'],
            'README.md': ['docs'],
            'AGENTS.md': ['docs'],
            '.github/pull_request_template.md': ['docs'],
            '.github/ISSUE_TEMPLATE/config.yml': ['docs'],
            '.claude/agents/permissions-reviewer.md': ['docs'],
            '.codex/agents/permissions-reviewer.toml': ['docs'],
            'docs/design/screens/home-1.png': ['docs'],
            'tool/check_design_docs.py': ['docs'],
            'lib/main.dart': ['dart'],
            'test/widget_test.dart': ['dart'],
            'pubspec.yaml': ['dart'],
            'analysis_options.yaml': ['dart'],
            'l10n.yaml': ['dart'],
            'web/index.html': ['dart'],
            'pubspec.lock': ['dart', 'lock'],
            'supabase/migrations/20261201000000_initial.sql': ['supabase'],
            'supabase/config.test.jsonc': ['supabase'],
            'supabase/functions/catalog/index.ts': ['functions'],
            'supabase/functions/.dvmrc': ['functions'],
            'android/app/build.gradle.kts': ['android'],
            'ios/Podfile': ['ios'],
            '.github/workflows/ci.yml': ['ci'],
            '.github/actions/setup-flutter/action.yml': ['ci'],
            'tool/ci/classify_changes.py': ['ci'],
        }
        for path, expected in cases.items():
            self.assertEqual(on(classify_changes.classify([path])), expected, path)

    def test_unknown_path_gets_the_full_check(self):
        for path in ('.editorconfig', '.gitignore', 'config/supabase.example.json', 'tool/other.py', 'Makefile'):
            self.assertEqual(on(classify_changes.classify([path])), ['dart'], path)

    def test_markdown_inside_a_platform_folder_follows_the_folder(self):
        self.assertEqual(on(classify_changes.classify(['ios/README.md'])), ['ios'])

    def test_mixed_change(self):
        self.assertEqual(on(classify_changes.classify(['docs/workflow.md', 'lib/main.dart'])), ['dart', 'docs'])

    def test_deletion_and_rename_are_plain_paths(self):
        # `git diff --name-only --no-renames` lists the old and the new path.
        self.assertEqual(on(classify_changes.classify(['lib/old.dart', 'docs/new.md'])), ['dart', 'docs'])

    def test_empty_diff_starts_nothing(self):
        self.assertEqual(on(classify_changes.classify(['', '  '])), [])

    def test_prefix_is_a_folder_not_a_name(self):
        self.assertEqual(on(classify_changes.classify(['docs_old/file.txt', 'iosx/file'])), ['dart'])

    def test_everything_is_every_linux_check_and_leaves_ios_to_its_own_triggers(self):
        self.assertEqual(on(classify_changes.everything()), ['android', 'ci', 'dart', 'docs', 'functions', 'lock', 'supabase'])


class PluginSets(unittest.TestCase):
    def setUp(self):
        with open(os.path.join(HERE, 'fixtures', 'plugins_url_launcher.json'), encoding='utf-8') as handle:
            self.document = json.load(handle)

    def test_name_and_version_of_native_plugins_only(self):
        sets = plugin_sets.native_sets(self.document)
        self.assertEqual(sets['ios'], {'url_launcher_ios@6.4.2'})
        self.assertEqual(sets['android'], {'url_launcher_android@6.3.35'})

    def test_no_file_means_no_plugin(self):
        with tempfile.TemporaryDirectory() as empty:
            self.assertEqual(plugin_sets.load(empty), {'android': set(), 'ios': set()})

    def test_added_plugin_changes_both_platforms(self):
        difference = plugin_sets.compare(plugin_sets.native_sets({}), plugin_sets.native_sets(self.document))
        self.assertTrue(difference['android'] and difference['ios'])

    def test_version_bump_changes_only_its_platform(self):
        bumped = json.loads(json.dumps(self.document).replace('url_launcher_ios-6.4.2', 'url_launcher_ios-6.4.1'))
        difference = plugin_sets.compare(plugin_sets.native_sets(bumped), plugin_sets.native_sets(self.document))
        self.assertEqual(difference['ios'], ['url_launcher_ios@6.4.1', 'url_launcher_ios@6.4.2'])
        self.assertEqual(difference['android'], [])

    def test_pub_cache_location_is_irrelevant(self):
        moved = json.loads(json.dumps(self.document).replace('/home/runner/', '/Users/someone/'))
        difference = plugin_sets.compare(plugin_sets.native_sets(moved), plugin_sets.native_sets(self.document))
        self.assertEqual(difference, {'android': [], 'ios': []})

    def test_dart_only_implementation_is_ignored(self):
        document = {'plugins': {'ios': [{'name': 'p', 'path': '/c/p-1.0.0/', 'native_build': False}]}}
        self.assertEqual(plugin_sets.native_sets(document)['ios'], set())


class CiOk(unittest.TestCase):
    def needs(self, **results):
        base = {'changes': 'success', 'docs': 'skipped', 'dart': 'skipped', 'android': 'skipped', 'ios': 'skipped'}
        base.update(results)
        return {name: {'result': result} for name, result in base.items()}

    def test_green_when_everything_passed_or_was_skipped(self):
        self.assertEqual(ci_ok.verdict(self.needs(docs='success', dart='success')), [])
        self.assertEqual(ci_ok.verdict(self.needs()), [])

    def test_red_when_a_job_failed(self):
        self.assertEqual(ci_ok.verdict(self.needs(dart='failure')), ['dart: failure'])

    def test_red_when_a_job_was_cancelled(self):
        self.assertEqual(ci_ok.verdict(self.needs(ios='cancelled')), ['ios: cancelled'])

    def test_red_when_changes_did_not_succeed(self):
        for result in ('failure', 'cancelled', 'skipped'):
            self.assertEqual(ci_ok.verdict(self.needs(changes=result)), ['changes: %s' % result])

    def test_every_problem_is_named(self):
        self.assertEqual(ci_ok.verdict(self.needs(docs='failure', android='cancelled')), ['android: cancelled', 'docs: failure'])


class CheckL10n(unittest.TestCase):
    def project(self, config=None, report=None):
        directory = tempfile.mkdtemp()
        if config is not None:
            with open(os.path.join(directory, 'l10n.yaml'), 'w', encoding='utf-8') as handle:
                handle.write(config)
        if report is not None:
            with open(os.path.join(directory, 'l10n_untranslated.json'), 'w', encoding='utf-8') as handle:
                handle.write(report)
        return directory

    CONFIG = 'arb-dir: lib/l10n\nuntranslated-messages-file: l10n_untranslated.json\n'

    def test_not_configured_passes_and_says_so(self):
        code, lines = check_l10n.check(self.project())
        self.assertEqual(code, 0)
        self.assertIn('not configured', lines[0])

    def test_complete_translations_pass(self):
        self.assertEqual(check_l10n.check(self.project(self.CONFIG, '{}'))[0], 0)

    def test_missing_key_fails_and_is_named(self):
        code, lines = check_l10n.check(self.project(self.CONFIG, '{"fr": ["onlyInEnglish"]}'))
        self.assertEqual(code, 1)
        self.assertIn('  fr: onlyInEnglish', lines)

    def test_config_without_the_option_fails(self):
        self.assertEqual(check_l10n.check(self.project('arb-dir: lib/l10n\n'))[0], 1)

    def test_report_not_generated_fails(self):
        self.assertEqual(check_l10n.check(self.project(self.CONFIG))[0], 1)


class CheckLinks(unittest.TestCase):
    def test_broken_and_valid_links(self):
        root = tempfile.mkdtemp()
        os.mkdir(os.path.join(root, 'docs'))
        with open(os.path.join(root, 'docs', 'a.md'), 'w', encoding='utf-8') as handle:
            handle.write('[ok](b.md) [anchor](b.md#x) [web](https://example.com) [gone](missing.md)\n```\n[code](nope.md)\n```\n')
        with open(os.path.join(root, 'docs', 'b.md'), 'w', encoding='utf-8') as handle:
            handle.write('[up](../docs/a.md)\n')
        errors, count = check_links.broken_links(root, ['docs/a.md', 'docs/b.md'])
        self.assertEqual(errors, ['docs/a.md: broken link missing.md'])
        self.assertEqual(count, 4)


class CheckFlutterVersion(unittest.TestCase):
    COMMIT = 'ae9b586f34a8443573f82ef57c3bf914a908cbf7'

    def repo(self, readme, workflow, on_demand=None, on_demand_commit=None):
        root = tempfile.mkdtemp()
        os.makedirs(os.path.join(root, '.github', 'workflows'))
        with open(os.path.join(root, 'README.md'), 'w', encoding='utf-8') as handle:
            handle.write('Requires Flutter %s (Dart 3.14.0).\n' % readme)
        with open(os.path.join(root, '.github', 'workflows', 'ci.yml'), 'w', encoding='utf-8') as handle:
            handle.write('env:\n  FLUTTER_VERSION: %s\n  FLUTTER_COMMIT: %s\n' % (workflow, self.COMMIT))
            handle.write('jobs:\n  a:\n    with:\n      flutter-version: ${{ needs.changes.outputs.flutter-version }}\n')
        if on_demand:
            with open(os.path.join(root, '.github', 'workflows', 'native-on-demand.yml'), 'w', encoding='utf-8') as handle:
                handle.write('jobs:\n  a:\n    with:\n      flutter-version: "%s"\n      flutter-commit: %s\n'
                             % (on_demand, on_demand_commit or self.COMMIT))
        return root

    def test_same_and_different(self):
        self.assertEqual(check_flutter_version.versions(self.repo('3.50.1', '3.50.1')), ('3.50.1', '3.50.1'))
        readme, workflow = check_flutter_version.versions(self.repo('3.50.0', '3.50.1'))
        self.assertNotEqual(readme, workflow)

    def test_no_problem_when_every_file_agrees(self):
        self.assertEqual(check_flutter_version.problems(self.repo('3.50.1', '3.50.1', '3.50.1')), [])

    def test_readme_that_differs_is_named(self):
        self.assertIn('README.md says 3.50.0', check_flutter_version.problems(self.repo('3.50.0', '3.50.1'))[0])

    def test_literal_version_in_another_workflow_is_checked(self):
        found = check_flutter_version.problems(self.repo('3.50.1', '3.50.1', '3.49.0'))
        self.assertEqual(len(found), 1)
        self.assertIn('native-on-demand.yml writes the Flutter version 3.49.0', found[0])

    def test_literal_commit_in_another_workflow_is_checked(self):
        found = check_flutter_version.problems(self.repo('3.50.1', '3.50.1', '3.50.1', '0' * 40))
        self.assertEqual(len(found), 1)
        self.assertIn('writes the Flutter commit', found[0])


class CheckMigrations(unittest.TestCase):
    def test_valid_names(self):
        self.assertEqual(check_migrations.problems(['20261201155433_initial.sql', '20261202090000_add_rooms_2.sql']), [])

    def test_name_outside_the_convention(self):
        for name in ('initial.sql', '202612011554_initial.sql', '20261201155433_Initial.sql',
                     '20261201155433-initial.sql', '20261201155433_initial.SQL', '20261201155433_.sql'):
            self.assertEqual(len(check_migrations.problems([name])), 1, name)

    def test_version_that_is_not_a_date(self):
        self.assertIn('not a date', check_migrations.problems(['20261332250000_initial.sql'])[0])

    def test_two_files_with_the_same_version(self):
        found = check_migrations.problems(['20261201155433_a.sql', '20261201155433_b.sql'])
        self.assertEqual(found, ['20261201155433_b.sql: same version as 20261201155433_a.sql'])


    def test_a_table_needs_a_test_file(self):
        table = {'a.sql': 'begin;\nCREATE TABLE public.rooms (id uuid);'}
        self.assertEqual(len(check_migrations.untested(table, [])), 1)
        self.assertEqual(len(check_migrations.untested(table, ['two_connections.sh'])), 1)
        self.assertEqual(check_migrations.untested(table, ['001_rooms.sql']), [])

    def test_no_table_needs_no_test(self):
        for sql in ('-- create table later\nselect 1;', 'alter table a add b int;', ''):
            self.assertEqual(check_migrations.untested({'a.sql': sql}, []), [], sql)


class ReplayFailure(unittest.TestCase):
    def test_sql_errors_and_test_results_are_the_project(self):
        for output in ('ERROR: relation "a" does not exist (SQLSTATE 42P01)',
                       '# Looks like you failed 1 test of 2\nFiles=1, Tests=2\nResult: FAIL\n',
                       'not ok 2 - a member reads the room',
                       'psql:/tests/001.sql:4: ERROR:  syntax error at or near "selec"'):
            self.assertEqual(replay_failure.kind(output), 'project', output)

    def test_anything_else_is_infrastructure(self):
        for output in ('failed to pull docker image: toomanyrequests',
                       'supabase_db_tied-test container is not ready: unhealthy',
                       'failed to connect to postgres: connection refused', ''):
            self.assertEqual(replay_failure.kind(output), 'infrastructure', output)


class Redact(unittest.TestCase):
    def test_values_are_replaced_by_their_shape(self):
        # Built here, not written out: nothing in this file has the shape of a key.
        for secret in ('eyJ' + 'a' * 20 + '.' + 'eyJ' + 'b' * 20 + '.' + 'c' * 20,
                       'sb_' + 'secret_' + 'x' * 30,
                       'sb_' + 'publishable_' + 'y' * 30,
                       'postgresql://' + 'user:word' + '@127.0.0.1:55322/postgres',
                       '0123456789abcdef' * 4):
            shown = redact.redact('Value: %s\n' % secret)
            self.assertEqual(shown, 'Value: [redacted]\n', secret)

    def test_errors_that_only_name_a_key_stay_readable(self):
        for line in ('ERROR: duplicate key value violates unique constraint "t_pkey" (SQLSTATE 23505)',
                     'ERROR: insert or update on table "a" violates foreign key constraint "a_b_fkey"',
                     'Applying migration 20261201155433_initial.sql...',
                     'API URL: http://127.0.0.1:55321',
                     'supabase_db_tied-test container is not ready: unhealthy',
                     'Applying migration 20261216120000_create_rooms_and_members.sql...',
                     'ERROR: relation "room_membership_invitations_pending" does not exist (SQLSTATE 42P01)',
                     'Key (id)=(1) already exists.',
                     'create index room_membership_invitations_pending_room_id_idx on t (id);'):
            self.assertEqual(redact.redact(line), line)

    def test_value_announced_by_its_label_is_replaced_whatever_its_shape(self):
        word = 'not-a-shape' + '-but-announced'
        for line, shown in (('JWT secret: %s' % word, 'JWT secret: [redacted]'),
                            ('"JWT_SECRET":"%s","API_URL":"http://127.0.0.1:55321"' % word,
                             '"JWT_SECRET":"[redacted]","API_URL":"http://127.0.0.1:55321"'),
                            ('password=%s' % word, 'password=[redacted]'),
                            ('| Secret key | %s |' % word, '| Secret key | [redacted] |')):
            self.assertEqual(redact.redact(line), shown)

    def test_long_base64_value_is_replaced(self):
        self.assertEqual(redact.redact('value %s==' % ('Gh7' * 14)), 'value [redacted]')

    def test_compact_json_keeps_what_is_not_a_credential(self):
        line = '{"API_URL":"http://127.0.0.1:55321","DB_URL":"postgresql://' + 'user:word' + '@127.0.0.1:55322/postgres","REGION":"local"}'
        self.assertEqual(redact.redact(line), '{"API_URL":"http://127.0.0.1:55321","DB_URL":"[redacted]","REGION":"local"}')

    def test_same_literal_twice_is_reported_once(self):
        root = CheckFlutterVersion().repo('3.50.1', '3.50.1', '3.49.0')
        path = os.path.join(root, '.github', 'workflows', 'native-on-demand.yml')
        with open(path, 'a', encoding='utf-8') as handle:
            handle.write('  b:\n    with:\n      flutter-version: "3.49.0"\n')
        self.assertEqual(len(check_flutter_version.problems(root)), 1)


class WebPublication(unittest.TestCase):
    """No key-shaped literal here: every value is put together at run time."""
    URL = 'https://abcdefgh.supabase.co'

    def token(self, **content):
        body = base64.urlsafe_b64encode(json.dumps(content).encode()).decode().rstrip('=')
        return '.'.join(('ey' + 'JhbGciOiJIUzI1NiJ9', body, 'c2lnbmF0dXJl'))

    def values(self, **changes):
        good = {'SUPABASE_URL': self.URL, 'SUPABASE_PUBLISHABLE_KEY': 'sb_' + 'publishable_' + 'x' * 20,
                'TIED_DATA_SOURCE': 'supabase'}
        return {name: value for name, value in {**good, **changes}.items() if value is not None}

    def test_good_values_pass_with_either_kind_of_public_key(self):
        self.assertEqual(web_publication.values_problems(self.values()), [])
        self.assertEqual(web_publication.values_problems(self.values(
            SUPABASE_PUBLISHABLE_KEY=self.token(role='anon'), TIED_PUBLIC_ADDRESS='https://tied.example')), [])

    def test_each_wrong_value_is_refused_and_named_without_being_shown(self):
        for name, value in (
                ('TIED_DATA_SOURCE', None), ('TIED_DATA_SOURCE', 'fixtures'), ('TIED_DATA_SOURCE', 'Supabase'),
                ('SUPABASE_URL', None), ('SUPABASE_URL', 'http://abcdefgh.supabase.co'),
                ('SUPABASE_URL', 'https://localhost'), ('SUPABASE_URL', 'https://127.0.0.1:54321'),
                ('SUPABASE_URL', 'https://192.168.1.4'), ('SUPABASE_URL', 'https://mac.local'),
                ('SUPABASE_URL', 'https://[::1]'), ('SUPABASE_URL', 'https://a.example/path'),
                ('SUPABASE_URL', 'https://name' + '@a.example'), ('SUPABASE_URL', 'https://a.example; script-src *'),
                ('SUPABASE_URL', 'https://x; script-src-elem * [a.example]'), ('SUPABASE_URL', 'https://a.example\n'),
                ('SUPABASE_URL', ' https://a.example'), ('SUPABASE_URL', 'https://a.example:+443'),
                ('SUPABASE_URL', 'https://a.example?x'), ('SUPABASE_URL', 'https://a.example#x'),
                ('TIED_PUBLIC_ADDRESS', 'zzzzzzzz'), ('TIED_PUBLIC_ADDRESS', 'http://localhost:8084'),
                ('SUPABASE_PUBLISHABLE_KEY', None), ('SUPABASE_PUBLISHABLE_KEY', ''),
                ('SUPABASE_PUBLISHABLE_KEY', 'sb_' + 'secret_' + 'y' * 20),
                ('SUPABASE_PUBLISHABLE_KEY', self.token(role='service_role')),
                ('TMDB_READ_TOKEN', 'zzzzzzzz'), ('TIED_START_SIGNED_OUT', 'true'),
                ('TIED_PLAYLIST', 'true')):
            with self.subTest(name=name, value=value):
                found = web_publication.values_problems(self.values(**{name: value}))
                self.assertEqual(len(found), 1, found)
                self.assertTrue(found[0].startswith(name + ':'))
                if value and value.lower() != 'supabase':
                    self.assertNotIn(value, found[0])

    def test_a_file_that_is_not_an_object_of_texts_is_refused(self):
        for values in ([], {'SUPABASE_URL': 1}):
            self.assertEqual(len(web_publication.values_problems(values)), 1)

    def build(self, **files):
        folder = pathlib.Path(tempfile.mkdtemp())
        good = {'index.html': '<html>', '_redirects': '/* /index.html 200', '_headers': 'connect-src %s' % self.URL,
                'main.dart.js': 'a="%s";b="%s"' % (self.URL, self.token(role='anon'))}
        for name, text in {**good, **files}.items():
            if text is not None:
                (folder / name).write_text(text, encoding='utf-8')
        return web_publication.build_problems(folder, self.URL)

    def test_result_of_the_build(self):
        self.assertEqual(self.build(), [])
        for files in ({'main.dart.js': 'nothing'}, {'index.html': None}, {'_headers': None}, {'_redirects': None},
                      {'_headers': 'connect-src {SUPABASE_ORIGIN}'},
                      {'x.json': 'k="sb_' + 'secret_' + 'y' * 20 + '"'},
                      {'x.js': self.token(role='service_role')},
                      # The shape of the TMDB read token: signed, without a role.
                      {'x.js': self.token(aud='abc', scopes=['api_read'])}):
            with self.subTest(files=list(files)):
                self.assertEqual(len(self.build(**files)), 1)

    def test_a_build_with_sample_data_is_refused(self):
        for name in web_publication.SAMPLES:
            with self.subTest(name=name):
                self.assertEqual(len(self.build(**{'part.js': 'a="%s"' % name})), 1)

    def test_a_build_with_the_text_of_the_flutter_template_is_refused(self):
        for name in ('index.html', 'manifest.json'):
            with self.subTest(name=name):
                self.assertEqual(len(self.build(**{name: 'a="A new Flutter project."'})), 1)

    def test_the_sample_names_looked_for_still_exist(self):
        # A renamed fixture would leave the check above looking for nothing.
        folder = web_publication.ROOT / 'lib' / 'data' / 'fixtures'
        source = ''.join(p.read_text(encoding='utf-8') for p in folder.rglob('*.dart'))
        for name in web_publication.SAMPLES:
            with self.subTest(name=name):
                self.assertTrue(name.isascii() and "'%s'" % name in source)

    def test_a_name_that_may_be_a_key_is_not_shown(self):
        found = web_publication.values_problems(self.values(**{'sb_' + 'secret_' + 'y' * 20: 'x'}))
        self.assertEqual(found, ['a name: this name is not a known build value'])

    def run_command(self, values, built=None):
        """Runs the command with a false `flutter` that writes [built]; an earlier build is already there."""
        root = pathlib.Path(tempfile.mkdtemp())
        folder = root / 'build' / 'web'
        folder.mkdir(parents=True)
        (folder / 'earlier.js').write_text('fixtures', encoding='utf-8')
        path = root / 'values.json'
        path.write_text(json.dumps(values), encoding='utf-8')

        def flutter(*_, **__):
            self.assertFalse(folder.exists(), 'the earlier build is gone before the new one starts')
            folder.mkdir(parents=True)
            for name, text in built.items():
                (folder / name).write_text(text, encoding='utf-8')

        with mock.patch.object(web_publication, 'ROOT', root), mock.patch.object(web_publication, 'BUILD', folder), \
                mock.patch.object(web_publication.subprocess, 'run', side_effect=flutter) as run, \
                contextlib.redirect_stderr(io.StringIO()), contextlib.redirect_stdout(io.StringIO()):
            return web_publication.main([str(path)]), run.called, folder

    def test_wrong_values_start_no_build_and_leave_none(self):
        code, called, folder = self.run_command(self.values(TIED_DATA_SOURCE='fixtures'))
        self.assertEqual((code, called, folder.exists()), (1, False, False))

    def test_a_good_build_is_kept_with_its_header_filled_in(self):
        code, _, folder = self.run_command(self.values(), {
            'index.html': '<html>', 'main.dart.js': self.URL, '_redirects': '/* /index.html 200',
            '_headers': 'connect-src {SUPABASE_ORIGIN};'})
        self.assertEqual(code, 0)
        self.assertEqual((folder / '_headers').read_text(encoding='utf-8'), 'connect-src %s;' % self.URL)

    def test_a_refused_build_is_deleted(self):
        good = {'index.html': '<html>', 'main.dart.js': self.URL, '_redirects': '/* /index.html 200',
                '_headers': '{SUPABASE_ORIGIN}'}
        for built in ({**good, 'x.js': self.token(role='service_role')},
                      {name: text for name, text in good.items() if name != '_headers'}):
            code, _, folder = self.run_command(self.values(), built)
            self.assertEqual((code, folder.exists()), (1, False))


class AndroidPublication(unittest.TestCase):
    URL = WebPublication.URL
    token, values = WebPublication.token, WebPublication.values
    APP = 'base/lib/arm64-v8a/libapp.so'

    def library(self, text='', align=0x4000, bits=2):
        """The smallest ELF file with one segment to load."""
        header = b'\x7fELF' + bytes([bits, 1, 1]) + bytes(9)
        header += struct.pack('<HHIQQQIHHHHHH', 3, 183, 1, 0, 64, 0, 0, 64, 56, 1, 0, 0, 0)
        return header + struct.pack('<IIQQQQQQ', 1, 5, 0, 0, 0, 0, 0, align) + text.encode()

    def bundle(self, owner='CN=Philippe', **files):
        path = pathlib.Path(tempfile.mkdtemp()) / 'app.aab'
        with zipfile.ZipFile(path, 'w') as archive:
            for name, content in {self.APP: self.library(self.URL), **files}.items():
                archive.writestr(name, content)
        with mock.patch.object(android_publication, 'signer', return_value=owner):
            return android_publication.bundle_problems(path, self.URL)

    def test_a_phone_needs_the_public_address(self):
        self.assertEqual(len(android_publication.values_problems(self.values())), 1)
        self.assertEqual(android_publication.values_problems(self.values(TIED_PUBLIC_ADDRESS='https://tied.example')), [])
        self.assertEqual(len(android_publication.values_problems(self.values(TIED_PUBLIC_ADDRESS='http://tied.example'))), 1)

    def test_result_of_the_build(self):
        self.assertEqual(self.bundle(), [])
        for files in ({self.APP: self.library('nothing')},
                      {self.APP: self.library(self.URL, align=0x1000)},
                      {'base/assets/x.json': 'sb_' + 'secret_' + 'y' * 20},
                      {'base/assets/x': self.token(role='service_role')},
                      {'base/dex/x': web_publication.SAMPLES[0]}):
            with self.subTest(files=list(files)):
                self.assertEqual(len(self.bundle(**files)), 1)

    def test_only_64_bit_libraries_need_large_pages(self):
        self.assertEqual(self.bundle(**{'base/lib/armeabi-v7a/libx.so': self.library(align=0x1000, bits=1)}), [])

    def test_a_missing_or_debug_signature_is_refused(self):
        for owner in (None, 'C=US, O=Android, CN=Android Debug'):
            with self.subTest(owner=owner):
                self.assertEqual(len(self.bundle(owner=owner)), 1)

    def test_the_owner_is_read_from_keytool(self):
        for shown, owner in (('Signer #1:\n\nOwner: CN=Android Debug, O=Android\nIssuer: CN=x\n', 'CN=Android Debug, O=Android'),
                             ('Not a signed jar file\n', None)):
            with mock.patch.object(subprocess, 'run', return_value=mock.Mock(stdout=shown)):
                self.assertEqual(android_publication.signer('app.aab'), owner)

    def run_command(self, values, key=True, owner='CN=Philippe', late_failure=False):
        """Runs the command with a false `flutter`; an earlier bundle is already there."""
        root = pathlib.Path(tempfile.mkdtemp())
        bundle = root / 'app.aab'
        bundle.write_text('earlier', encoding='utf-8')
        (root / 'android').mkdir()
        if key:
            (root / 'android' / 'key.properties').write_text('x', encoding='utf-8')
        path = root / 'values.json'
        path.write_text(json.dumps(values), encoding='utf-8')

        def flutter(*_, **__):
            self.assertFalse(bundle.exists(), 'the earlier bundle is gone before the new build starts')
            with zipfile.ZipFile(bundle, 'w') as archive:
                archive.writestr(self.APP, self.library(self.URL))
            if late_failure:
                raise subprocess.CalledProcessError(1, 'flutter')

        with mock.patch.object(android_publication, 'ROOT', root), mock.patch.object(android_publication, 'BUNDLE', bundle), \
                mock.patch.object(android_publication, 'signer', return_value=owner), \
                mock.patch.object(subprocess, 'run', side_effect=flutter) as run, \
                contextlib.redirect_stderr(io.StringIO()), contextlib.redirect_stdout(io.StringIO()):
            try:
                code = android_publication.main([str(path)])
            except subprocess.CalledProcessError:
                code = 'raised'
            return code, run.called, bundle.exists()

    def test_the_command(self):
        good = self.values(TIED_PUBLIC_ADDRESS='https://tied.example')
        self.assertEqual(self.run_command(good), (0, True, True))
        self.assertEqual(self.run_command(self.values()), (1, False, False))
        self.assertEqual(self.run_command(good, key=False), (1, False, False))
        self.assertEqual(self.run_command(good, owner='CN=Android Debug'), (1, True, False))
        self.assertEqual(self.run_command(good, late_failure=True), ('raised', True, False), 'nothing unchecked is left')


class IosPublication(unittest.TestCase):
    """The Apple tools are false here: no signed file of Tied exists yet (#279)."""
    URL, TEAM, ID = WebPublication.URL, 'ABCDE12345', 'ABCDE12345.dev.nexusvault.tied'
    token, values = WebPublication.token, WebPublication.values
    OPTIONS = {'method': 'app-store-connect', 'teamID': TEAM}

    def app(self, folder, files=None, identifier='dev.nexusvault.tied'):
        good = {ios_publication.APP: self.URL.encode(), 'Info.plist': plistlib.dumps({'CFBundleIdentifier': identifier})}
        for name, content in {**good, **(files or {})}.items():
            (folder / name).parent.mkdir(parents=True, exist_ok=True)
            (folder / name).write_bytes(content)
        return folder

    def content(self, *args, **kwargs):
        return ios_publication.content_problems(self.app(pathlib.Path(tempfile.mkdtemp()), *args, **kwargs), self.URL)

    def test_content(self):
        self.assertEqual(self.content(), [])
        for files in ({ios_publication.APP: b'nothing'}, {'x': ('sb_' + 'secret_' + 'y' * 20).encode()},
                      {'x': self.token(role='service_role').encode()}, {'x': web_publication.SAMPLES[0].encode()}):
            with self.subTest(files=list(files)):
                self.assertEqual(len(self.content(files)), 1)
        self.assertEqual(len(self.content(identifier='com.other')), 1)

    def signature(self, verified=True, rights=None, **profile):
        whole = {'ExpirationDate': datetime.datetime(2100, 1, 1), 'TeamIdentifier': [self.TEAM],
                 'Entitlements': {'application-identifier': self.ID, 'get-task-allow': False}, **profile}
        rights = {'application-identifier': self.ID} if rights is None else rights

        def tool(command, **_):
            if '--verify' in command:
                self.assertTrue({'--deep', '--strict'} <= set(command) and any(self.TEAM in part for part in command))
                return mock.Mock(returncode=0 if verified else 1)
            shown = whole if command[0] == 'security' else rights
            return mock.Mock(returncode=0 if shown else 1, stdout=plistlib.dumps(shown))

        with mock.patch.object(subprocess, 'run', side_effect=tool):
            return ios_publication.signature_problems(pathlib.Path('x.app'), self.TEAM)

    def test_signature(self):
        self.assertEqual(self.signature(), [])
        for case in ({'verified': False}, {'ProvisionedDevices': ['x']}, {'ProvisionsAllDevices': True},
                     {'ExpirationDate': datetime.datetime(2020, 1, 1)}, {'TeamIdentifier': ['OTHER12345']},
                     {'Entitlements': {'application-identifier': self.TEAM + '.*'}},
                     {'Entitlements': {'application-identifier': self.ID, 'get-task-allow': True}},
                     {'rights': {'application-identifier': 'OTHER12345.dev.nexusvault.tied'}}, {'rights': {}},
                     {'rights': {'application-identifier': self.ID, 'get-task-allow': True}}):
            with self.subTest(case=case):
                self.assertEqual(len(self.signature(**case)), 1)

    def test_a_missing_profile_is_refused(self):
        with mock.patch.object(subprocess, 'run', return_value=mock.Mock(returncode=1, stdout=b'')):
            self.assertEqual(len(ios_publication.signature_problems(pathlib.Path('x.app'), self.TEAM)), 2)

    def run_command(self, values=None, options=OPTIONS, team=TEAM, platform='darwin', ipas=1, files=None, fails=None,
                    signature=()):
        """Runs the command with a false `flutter`; an earlier .ipa, archive and other files are already there."""
        root = pathlib.Path(tempfile.mkdtemp())
        ipa, archive = root / 'build/ios/ipa', root / 'build/ios/archive/Runner.xcarchive'
        for path in (ipa / 'earlier.ipa', archive / 'x', root / 'build/ios/other/x', root / 'build/ios/archive/other'):
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text('x', encoding='utf-8')
        project = root / 'ios/Runner.xcodeproj/project.pbxproj'
        project.parent.mkdir(parents=True)
        project.write_text('DEVELOPMENT_TEAM = %s;\n' % self.TEAM + 'DEVELOPMENT_TEAM = %s;\n' % team, encoding='utf-8')
        if options is not None:
            (root / 'ios/ExportOptions.plist').write_bytes(plistlib.dumps(options))
        path = root / 'values.json'
        path.write_text(json.dumps(values or self.values(TIED_PUBLIC_ADDRESS='https://tied.example')), encoding='utf-8')
        called = []

        def tool(command, env=None, **_):
            if command[0] == 'flutter':
                called.append(command)
                self.assertFalse(ipa.exists() or archive.exists(), 'the earlier build is gone first')
                self.assertFalse([name for name in env if name.startswith('FLUTTER_XCODE_')])
                self.assertIn('PATH', env)
                archive.mkdir(parents=True)
                ipa.mkdir()
                for i in range(ipas):
                    (ipa / ('%d.ipa' % i)).write_text('x', encoding='utf-8')
            if command[0] == 'ditto':
                self.app(pathlib.Path(command[-1], 'Payload', 'Runner.app'), files)
            if command[0] == fails:
                raise KeyboardInterrupt if fails == 'flutter' else subprocess.CalledProcessError(1, fails)

        with mock.patch.object(ios_publication, 'ROOT', root), mock.patch.object(sys, 'platform', platform), \
                mock.patch.dict(os.environ, FLUTTER_XCODE_DEVELOPMENT_TEAM='OTHER12345'), \
                mock.patch.object(ios_publication, 'signature_problems', return_value=list(signature)), \
                mock.patch.object(subprocess, 'run', side_effect=tool), \
                contextlib.redirect_stderr(io.StringIO()), contextlib.redirect_stdout(io.StringIO()):
            try:
                code = ios_publication.main([str(path)])
            except (subprocess.CalledProcessError, KeyboardInterrupt):
                code = 'raised'
        self.assertTrue((root / 'build/ios/other/x').exists() and (root / 'build/ios/archive/other').exists())
        self.assertEqual(ipa.exists(), archive.exists(), 'both stay, or neither')
        return code, bool(called), ipa.exists()

    def test_a_good_build_is_kept(self):
        self.assertEqual(self.run_command(), (0, True, True))
        self.assertEqual(self.run_command(options={**self.OPTIONS, 'destination': 'export'}), (0, True, True))

    def test_nothing_is_built_nor_signed(self):
        for case in ({'values': self.values()}, {'options': None}, {'options': []}, {'options': {'method': 'app-store-connect'}},
                     {'options': {'teamID': self.TEAM}}, {'options': {**self.OPTIONS, 'method': 'development'}},
                     {'options': {**self.OPTIONS, 'destination': 'upload'}}, {'team': 'OTHER12345'}, {'team': '""'}):
            with self.subTest(case=case):
                self.assertEqual(self.run_command(**case), (1, False, False))

    def test_no_team_on_either_side_is_refused(self):
        root = pathlib.Path(tempfile.mkdtemp())
        (root / 'ios/Runner.xcodeproj').mkdir(parents=True)
        (root / 'ios/Runner.xcodeproj/project.pbxproj').write_text('DEVELOPMENT_TEAM = "";\n', encoding='utf-8')
        (root / 'ios/ExportOptions.plist').write_bytes(plistlib.dumps({'method': 'app-store-connect', 'teamID': ''}))
        self.assertEqual(len(ios_publication.export_problems(root)[1]), 1)

    def test_a_refused_or_unfinished_build_is_deleted(self):
        for case in ({'ipas': 0}, {'ipas': 2}, {'files': {'x': web_publication.SAMPLES[0].encode()}}, {'signature': ['x']}):
            with self.subTest(case=case):
                self.assertEqual(self.run_command(**case), (1, True, False))
        for tool in ('flutter', 'ditto'):
            with self.subTest(fails=tool):
                self.assertEqual(self.run_command(fails=tool), ('raised', True, False))

    def test_another_system_removes_nothing(self):
        self.assertEqual(self.run_command(platform='linux'), (1, False, True))

    def test_the_session_stays_out_of_phone_backups(self):
        # The session is encrypted (#128), with a key that stays in the phone:
        # put back elsewhere, the files are of no use.
        main = web_publication.ROOT / 'android' / 'app' / 'src' / 'main'
        manifest = (main / 'AndroidManifest.xml').read_text(encoding='utf-8')
        self.assertIn('android:allowBackup="false"', manifest)
        self.assertIn('android:dataExtractionRules="@xml/data_extraction_rules"', manifest)
        rules = ElementTree.parse(main / 'res' / 'xml' / 'data_extraction_rules.xml').getroot()
        for mode in ('cloud-backup', 'device-transfer'):
            with self.subTest(mode=mode):
                self.assertEqual(rules.findall(mode + '/include'), [])
                left_out = {rule.get('domain') for rule in rules.findall(mode + '/exclude') if rule.get('path') == '.'}
                self.assertLessEqual({'root', 'file', 'database', 'sharedpref', 'external'}, left_out)


if __name__ == '__main__':
    unittest.main()
