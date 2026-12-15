/// How the store writes the time of day: `4:17 PM` or `16:17`. Chosen on
/// Edit store details and kept in the store profile; read the one in use
/// from `StoreProfileState.current.timeFormat`.
enum TimeFormat {
  h12('12hr'),
  h24('24hr');

  const TimeFormat(this.code);

  /// Shown on the Edit Store control and saved in the profile.
  final String code;

  /// The format saved as [raw]; [h24] for stores saved before the setting
  /// existed, as every time was shown that way.
  static TimeFormat fromCode(dynamic raw) =>
      raw?.toString().trim().toLowerCase() == h12.code ? h12 : h24;

  static String _two(int n) => n.toString().padLeft(2, '0');

  static int _hour12(int hour) => hour % 12 == 0 ? 12 : hour % 12;

  static String _period(int hour) => hour < 12 ? 'AM' : 'PM';

  /// The time of day of [t], e.g. `4:17 PM` or `16:17`.
  String time(DateTime t, {bool seconds = false}) {
    final String tail =
        ':${_two(t.minute)}${seconds ? ':${_two(t.second)}' : ''}';
    return this == h12
        ? '${_hour12(t.hour)}$tail ${_period(t.hour)}'
        : '${_two(t.hour)}$tail';
  }

  /// A whole hour of the day (0 – 23), e.g. `4 PM` or `16:00`.
  String hour(int hour) =>
      this == h12 ? '${_hour12(hour)} ${_period(hour)}' : '${_two(hour)}:00';
}
