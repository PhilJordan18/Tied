import 'package:flutter_test/flutter_test.dart';
import 'package:tied/app/app_links.dart';
import 'package:tied/app/app_routes.dart';
import 'package:tied/session/name_gate.dart';

AppLink? parse(String location) => parseAppLink(Uri.parse(location));

void main() {
  group('route parsing', () {
    test('every page of the app', () {
      expect(parse('/'), (kind: AppLinkKind.home, id: null));
      expect(parse('/rooms'), (kind: AppLinkKind.rooms, id: null));
      expect(parse('/discover'), (kind: AppLinkKind.discover, id: null));
      expect(parse('/discover/result'), (
        kind: AppLinkKind.searchResult,
        id: null,
      ));
      expect(parse('/my-list'), (kind: AppLinkKind.myList, id: null));
      expect(parse('/me'), (kind: AppLinkKind.profile, id: null));
      expect(parse('/me/appearance')?.kind, AppLinkKind.appearance);
      expect(parse('/me/language')?.kind, AppLinkKind.language);
      expect(parse('/me/name')?.kind, AppLinkKind.rename);
      expect(parse('/sign-in')?.kind, AppLinkKind.signIn);
      expect(parse('/name')?.kind, AppLinkKind.name);
      expect(parse('/privacy')?.kind, AppLinkKind.privacy);
      expect(parse('/sign-in/privacy')?.kind, AppLinkKind.signInPrivacy);
      expect(parse('/me/privacy')?.kind, AppLinkKind.profilePrivacy);
    });

    test('room, title and invitation carry their identifier', () {
      expect(parse('/rooms/new'), (kind: AppLinkKind.newRoom, id: null));
      expect(parse('/rooms/r1/members'), (kind: AppLinkKind.members, id: 'r1'));
      expect(parse('/rooms/r1/history'), (kind: AppLinkKind.history, id: 'r1'));
      expect(parse(AppPaths.history('r1'))?.kind, AppLinkKind.history);
      // A session of the room: the room is the id (#51).
      expect(parse('/rooms/r1/history/correct/s1'), (
        kind: AppLinkKind.correct,
        id: 'r1',
      ));
      expect(parse(AppPaths.corrections('r1', 's1')), (
        kind: AppLinkKind.corrections,
        id: 'r1',
      ));
      expect(parse(AppPaths.deleted('r1')), (
        kind: AppLinkKind.deleted,
        id: 'r1',
      ));
      expect(parse('/rooms/fx-room-nous-deux'), (
        kind: AppLinkKind.room,
        id: 'fx-room-nous-deux',
      ));
      expect(parse('/titles/fx-title-86'), (
        kind: AppLinkKind.title,
        id: 'fx-title-86',
      ));
      expect(parse('/invite#Ab3_x-9'), (
        kind: AppLinkKind.invitation,
        id: 'Ab3_x-9',
      ));
    });

    test('the helpers write what the parser reads', () {
      expect(parse(AppPaths.room('r1')), (kind: AppLinkKind.room, id: 'r1'));
      expect(parse(AppPaths.title('t1')), (kind: AppLinkKind.title, id: 't1'));
      expect(parse(AppPaths.watched('t1', at: (season: 2, number: 3))), (
        kind: AppLinkKind.watched,
        id: 't1',
      ));
      expect(parse(AppPaths.invitation('k1'))?.id, 'k1');
      expect(AppPaths.signInFrom('/rooms/r1'), '/sign-in?from=%2Frooms%2Fr1');
      expect(
        AppPaths.signInFrom(AppPaths.invitation('k1')),
        '/sign-in?from=%2Finvite#k1',
      );
    });

    test('of the query of a recording, only the episode comes back', () {
      expect(
        safeFrom('/titles/t1/watched?season=2&episode=3&next=//evil.example'),
        '/titles/t1/watched?season=2&episode=3',
      );
      expect(
        safeFrom('/titles/t1/watched?season=x&episode=//evil.example'),
        '/titles/t1/watched',
      );
    });

    test('a title started again, and the viewings (#53)', () {
      final again = AppPaths.watched('t1', again: true);
      expect(safeFrom(again), '/titles/t1/watched?again=1');
      expect(safeFrom('$again&next=//evil.example'), again);
      expect(safeFrom('/titles/t1/watched?again=2'), '/titles/t1/watched');
      const viewings = (kind: AppLinkKind.viewings, id: 't1');
      expect(parse(AppPaths.viewings('t1')), viewings);
      expect(parse('/titles/t1/viewings/'), viewings);
      expect(parse('/titles/a b/viewings'), isNull);
      expect(safeFrom('/titles/t1/viewings?x=1'), '/titles/t1/viewings');
    });

    test('one trailing slash and a query are accepted', () {
      expect(parse('/rooms/')?.kind, AppLinkKind.rooms);
      expect(parse('/rooms/r1/')?.id, 'r1');
      expect(parse('/rooms/r1?tab=2')?.id, 'r1');
    });

    test('unknown addresses and malformed identifiers are not pages', () {
      for (final location in [
        '/nowhere',
        '/rooms/r1/extra',
        '/titles',
        '/invite',
        '/invite#',
        '/invite#a%20b',
        '/invite#a/b',
        '/invite#k1?x=1',
        '/invite#%',
        '/invite#${'a' * 129}',
        '/invite/k1',
        '/invite/k1#k1',
        '/Rooms',
        '/rooms//',
        '/rooms/a%20b',
        '/rooms/a.b',
        '/rooms/é',
        '/rooms/${'a' * 129}',
        '/titles/a%2Fb',
        '/me/appearance/x',
        '/rooms/r1/history/correct',
        '/rooms/r1/history/correct/a%20b',
        '/rooms/r1/history/corrections/a.b',
        '/rooms/r1/history/correct/s1/x',
      ]) {
        expect(parse(location), isNull, reason: location);
      }
    });
  });

  test('a request of the person is a page, never taken for a room', () {
    final link = parseAppLink(Uri.parse('/rooms/requests/r1'));
    expect(link, (kind: AppLinkKind.request, id: 'r1'));
    expect(parseAppLink(Uri.parse('/rooms/requests/a.b')), isNull);
    expect(AppPaths.request('r1'), '/rooms/requests/r1');
  });

  test('a copied text gives the token of its invitation', () {
    for (final text in [
      'https://tied.example/invite#k1',
      ' Viens !\nhttps://tied.example/invite#k1 \n',
      'tied://invite#k1',
      'tied:///invite#k1',
    ]) {
      expect(invitationTokenIn(text), 'k1', reason: text);
    }
    for (final text in [
      '',
      'invite k1',
      'https://tied.example/invite',
      'https://tied.example/rooms/k1',
      'https://tied.example/invite#a%20b',
      'http://[',
    ]) {
      expect(invitationTokenIn(text), isNull, reason: text);
    }
  });

  group('the return path after sign-in', () {
    test('a page of the app is kept', () {
      expect(safeFrom('/'), '/');
      expect(safeFrom('/rooms/r1'), '/rooms/r1');
      expect(safeFrom('/invite', token: 'k1'), '/invite#k1');
      expect(safeFrom('/rooms/r1', token: 'k1'), '/rooms/r1');
      expect(safeFrom('/me/language'), '/me/language');
      expect(safeFrom('/rooms/r1?x=1'), '/rooms/r1', reason: 'path only');
    });

    test('dot segments are resolved, and stay inside the app', () {
      expect(safeFrom('/rooms/../me'), '/me');
      expect(safeFrom('/rooms/%2e%2e'), '/');
      expect(safeFrom('/rooms/../../../etc'), isNull);
    });

    test('anything else is refused', () {
      for (final from in [
        null,
        '',
        'rooms/r1',
        'https://evil.example',
        'https://evil.example/rooms/r1',
        '//evil.example',
        '//evil.example/rooms/r1',
        '/\\evil.example',
        '\\\\evil.example',
        '/%2F%2Fevil.example',
        '/%5Cevil.example',
        'javascript:alert(1)',
        'tied:///rooms/r1',
        '/nowhere',
        '/sign-in',
        '/sign-in?from=/sign-in',
        '/name',
        '/name?from=/rooms',
        ' /rooms/r1',
        '/invite',
        '/invite#k1',
        '/invite/k1',
        '/rooms/r1#//evil.example',
      ]) {
        final kept = safeFrom(from);
        // The last one keeps its path and drops the fragment.
        expect(
          kept,
          from == '/rooms/r1#//evil.example' ? '/rooms/r1' : isNull,
          reason: '$from',
        );
      }
    });
  });

  group('a link received from the platform', () {
    test('both ways of writing a tied:// link give the same page', () {
      expect(inAppLocation(Uri.parse('tied:///rooms/r1')), '/rooms/r1');
      expect(inAppLocation(Uri.parse('tied://rooms/r1')), '/rooms/r1');
      expect(inAppLocation(Uri.parse('tied://invite#k1')), '/invite#k1');
      expect(inAppLocation(Uri.parse('tied:///invite#k1')), '/invite#k1');
      expect(inAppLocation(Uri.parse('tied://invite?x=1#k1')), '/invite#k1');
      expect(inAppLocation(Uri.parse('tied://rooms/r1#k1')), '/rooms/r1');
      expect(inAppLocation(Uri.parse('tied:///')), '/');
      expect(inAppLocation(Uri.parse('tied://')), '/');
      expect(
        inAppLocation(Uri.parse('tied:///sign-in?from=%2Frooms')),
        '/sign-in?from=%2Frooms',
      );
    });
  });

  group('the redirect', () {
    String? go(
      String location, {
      required bool signedIn,
      NameState name = NameState.present,
    }) => appRedirect(Uri.parse(location), signedIn: signedIn, name: name);

    test('signed in: every page opens', () {
      for (final location in [
        '/rooms',
        '/rooms/r1',
        '/titles/t1',
        '/invite#k1',
      ]) {
        expect(go(location, signedIn: true), isNull, reason: location);
      }
    });

    test('a hidden destination leads to the first one shown (#175)', () {
      for (final path in ['/', '/my-list']) {
        expect(go(path, signedIn: true), '/rooms');
        expect(
          appRedirect(
            Uri.parse(path),
            signedIn: true,
            name: NameState.present,
            destinations: AppDestination.values,
          ),
          isNull,
          reason: 'all shown, $path opens',
        );
      }
    });

    test(
      'signed out: a protected page leads to sign-in, with the way back',
      () {
        expect(go('/', signedIn: false), '/sign-in?from=%2F');
        expect(go('/rooms/r1', signedIn: false), '/sign-in?from=%2Frooms%2Fr1');
        expect(go('/me', signedIn: false), '/sign-in?from=%2Fme');
        expect(
          go('/rooms/r1/history/correct/s1', signedIn: false),
          '/sign-in?from=%2Frooms%2Fr1%2Fhistory%2Fcorrect%2Fs1',
        );
      },
    );

    test('signed out: the invitation, sign-in and unknown pages stay', () {
      expect(go('/invite#k1', signedIn: false), isNull);
      expect(go('/invite', signedIn: false), isNull);
      expect(go('/sign-in', signedIn: false), isNull);
      expect(go('/sign-in?from=%2Frooms%2Fr1', signedIn: false), isNull);
      expect(go('/nowhere', signedIn: false), isNull);
    });

    test('once signed in, sign-in leads to the page asked for', () {
      expect(go('/sign-in?from=%2Frooms%2Fr1', signedIn: true), '/rooms/r1');
      expect(go('/sign-in?from=%2Finvite#k1', signedIn: true), '/invite#k1');
      expect(go('/sign-in?from=%2Finvite', signedIn: true), '/');
      expect(go('/sign-in?from=%2Finvite#a%20b', signedIn: true), '/');
      expect(go('/sign-in?from=%2Frooms%2Fr1#k1', signedIn: true), '/rooms/r1');
      expect(go('/sign-in', signedIn: true), '/');
    });

    test('a hostile way back leads home', () {
      for (final from in [
        'https%3A%2F%2Fevil.example',
        '%2F%2Fevil.example',
        '%2F%5Cevil.example',
        '%2Fnowhere',
        '%2Fsign-in',
      ]) {
        expect(go('/sign-in?from=$from', signedIn: true), '/', reason: from);
      }
    });

    test('without a name, every page leads to the name page and back', () {
      String? nameless(String location) =>
          go(location, signedIn: true, name: NameState.absent);
      expect(nameless('/rooms/r1'), '/name?from=%2Frooms%2Fr1');
      expect(nameless('/invite#k1'), '/name?from=%2Finvite#k1');
      expect(nameless('/sign-in?from=%2Frooms%2Fr1'), '/rooms/r1');
      expect(nameless('/name?from=%2Frooms%2Fr1'), isNull, reason: 'no loop');
      expect(nameless('/nowhere'), isNull);
      expect(go('/name?from=%2Frooms%2Fr1', signedIn: true), '/rooms/r1');
      expect(go('/name?from=https%3A%2F%2Fevil.example', signedIn: true), '/');
      expect(
        go('/name?from=%2Frooms%2Fr1', signedIn: false),
        '/sign-in?from=%2Frooms%2Fr1',
      );
      expect(go('/name?from=%2Finvite#k1', signedIn: true), '/invite#k1');
      expect(
        go('/name?from=%2Finvite#k1', signedIn: false),
        '/sign-in?from=%2Finvite#k1',
      );
    });

    test('an unknown name asks nothing; only sign-in waits for it', () {
      for (final name in [NameState.unknown, NameState.awaited]) {
        expect(go('/rooms/r1', signedIn: true, name: name), isNull);
        expect(go('/name', signedIn: true, name: name), isNull);
      }
      expect(go('/sign-in', signedIn: true, name: NameState.awaited), isNull);
      expect(go('/sign-in', signedIn: true, name: NameState.unknown), '/');
    });

    test('a platform link is turned into its page first', () {
      expect(go('tied://rooms/r1', signedIn: true), '/rooms/r1');
      expect(go('tied:///rooms/r1', signedIn: false), '/rooms/r1');
    });
  });
}
