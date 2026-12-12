class TranscriptionSegment {
  final int index;
  final String text;
  final int startMs;
  final int endMs;

  TranscriptionSegment({
    required this.index,
    required this.text,
    required this.startMs,
    required this.endMs,
  });

  Duration get start => Duration(milliseconds: startMs);
  Duration get end => Duration(milliseconds: endMs);

  String _fmt(Duration d) {
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  String get startLabel => _fmt(start);
  String get endLabel => _fmt(end);

  Map<String, dynamic> toJson() => {
        'index': index,
        'text': text,
        'startMs': startMs,
        'endMs': endMs,
      };

  factory TranscriptionSegment.fromJson(Map<String, dynamic> j) =>
      TranscriptionSegment(
        index: j['index'] as int,
        text: j['text'] as String,
        startMs: j['startMs'] as int,
        endMs: j['endMs'] as int,
      );
}
