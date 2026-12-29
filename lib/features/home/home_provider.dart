import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../components/member_avatars.dart';
import '../../data/data_errors.dart';
import '../../data/history_repository.dart';
import '../../data/repository_providers.dart';
import '../../data/resumes_repository.dart';
import '../../data/sessions_repository.dart' show CatchUp;
import '../../data/retry.dart' show operationBudget;
import '../../data/rooms_repository.dart' show Member;
import '../solo/catch_up_provider.dart';

/// What Home shows (#22).
typedef HomeView = ({
  /// The latest activity first, then the rows: those with new episodes before
  /// the others, each in the order of the server (#23).
  List<Resume> cards,

  /// The titles of all of them, by id. One that could not be read is missing.
  Map<String, PastWork> works,

  /// Who is in the room of the first card; empty when it is not known.
  List<AvatarMember> people,

  /// Whether the person has watched nothing yet. Only without a card.
  bool fresh,
});

/// After a failed read it keeps its last answer.
final homeProvider = FutureProvider.autoDispose<HomeView>(
  (ref) => _load(ref).timeout(
    operationBudget,
    onTimeout: () => throw const DataFailure(FailureKind.timeout),
  ),
  // Nothing is retried behind the person's back: the page has a button.
  retry: (_, _) => null,
);

/// [cards] with the rows that have new episodes before the others. The first
/// card stays: it is always the latest activity.
List<Resume> _newFirst(List<Resume> cards) => [
  ...cards.take(1),
  for (final fresh in [true, false])
    for (final card in cards.skip(1))
      if ((card.newEpisodes != null) == fresh) card,
];

Future<HomeView> _load(Ref ref) async {
  final viewer = ref.watch(sessionGateProvider).currentMemberId;
  final resumes = ref.watch(resumesRepositoryProvider);
  final history = ref.watch(historyRepositoryProvider);
  final rooms = ref.watch(roomsRepositoryProvider);

  /// What only adds to the cards never takes them away.
  Future<T> or<T>(Future<T> call, T instead) async {
    try {
      return await call;
    } on DataFailure {
      return instead;
    }
  }

  // Read with the cards: the titles of the gaps come with theirs (#24).
  final gaps = ref
      .watch(catchUpsProvider.future)
      .then((all) => all, onError: (Object _) => const <CatchUp>[]);
  final cards = _newFirst(await resumes.resumes());
  if (cards.isEmpty) {
    return (
      cards: cards,
      works: const <String, PastWork>{},
      people: const <AvatarMember>[],
      // Not known: the page then says only what is sure.
      fresh: !await or(resumes.everWatched(), true),
    );
  }
  final works = or(
    history.works({
      for (final card in cards) ...[?card.workId, ?card.next?.workId],
      for (final gap in await gaps) gap.titleId,
    }),
    const <String, PastWork>{},
  );
  final people = or(switch (cards.first.room) {
    final room? => rooms.members(room.id),
    null => Future.value(const <Member>[]),
  }, const <Member>[]);
  return (
    cards: cards,
    works: await works,
    people: [
      for (final member in await people)
        (
          name: member.displayName,
          kind: member.id == viewer ? AvatarKind.viewer : AvatarKind.member,
        ),
    ],
    fresh: false,
  );
}
