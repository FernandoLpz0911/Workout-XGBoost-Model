/// Reads the notes people type on a set. Keywords only, so it can miss things.
/// The same words are listed in pipeline.py.
abstract final class SetNotes {
  static final _form = RegExp(
    r"wrong|unsure|too heavy|failed|couldn't|can't complete|sloppy"
    r'|lost balance|form (?:is|was)\s*(off|weird|bad)|feeling tricep|feeling arm|injury',
    caseSensitive: false,
  );
  static final _fatigue = RegExp(
    r'forearm|fatigued|tired|gave out|grip\s*(loose|gave|gone|tiring)'
    r'|arms gave|tiring out|limiting',
    caseSensitive: false,
  );
  static final _dropSet = RegExp(r'drop\s*set|no rest', caseSensitive: false);
  static final _warmup = RegExp(r'warm[\s-]?up', caseSensitive: false);

  /// "not tired today" is not a report of being tired, but "not bad, tired" is.
  static final _denied = RegExp(
    r"\b(not|no|nothing|wasn't|didn't|without)\s[^,.;]*$",
    caseSensitive: false,
  );
  static const _denialReach = 20;

  static bool isFormIssue(String note) => _reports(_form, note);
  static bool isFatigue(String note) => _reports(_fatigue, note);
  static bool isWarmup(String note) => _warmup.hasMatch(note);
  static bool isDropSet(String note) => _dropSet.hasMatch(note);

  static bool _reports(RegExp words, String note) =>
      words.allMatches(note).any((m) {
        final word = m[0]!.toLowerCase();
        if (word.startsWith("couldn't") || word.startsWith("can't")) {
          return true;
        }
        final from = m.start > _denialReach ? m.start - _denialReach : 0;
        return !_denied.hasMatch(note.substring(from, m.start));
      });
}
