import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

const skipAudioTargetSampleRateHz = 11025;
const skipAudioWindowSize = 2048;
const skipAudioHopSize = 1365;
const skipAudioAlgorithmVersion = 1;
const skipAudioFrameMs = skipAudioHopSize * 1000 / skipAudioTargetSampleRateHz;

class AudioPcmChunk {
  const AudioPcmChunk({
    required this.mediaStartMs,
    required this.samples,
    required this.sampleRateHz,
    this.discontinuity = false,
  });

  final int mediaStartMs;
  final Int16List samples;
  final int sampleRateHz;
  final bool discontinuity;
}

class FingerprintSegment {
  const FingerprintSegment({required this.startMs, required this.frames, required this.activeFlags});

  final int startMs;
  final Uint32List frames;
  final Uint8List activeFlags;

  int timeAt(int frame) => startMs + (frame * skipAudioFrameMs).round();
}

/// Normalizes unordered PCM coverage to half-open intervals inside one window.
List<(int, int)> mergeFingerprintCoverage(Iterable<(int, int)> ranges, {required int startMs, required int endMs}) {
  final sorted = [
    for (final (start, end) in ranges)
      if (start < end && start < endMs && end > startMs) (math.max(startMs, start), math.min(endMs, end)),
  ]..sort((a, b) => a.$1.compareTo(b.$1));
  final result = <(int, int)>[];
  for (final range in sorted) {
    if (result.isEmpty || range.$1 > result.last.$2 + 250) {
      result.add(range);
    } else {
      result.last = (result.last.$1, math.max(result.last.$2, range.$2));
    }
  }
  return result;
}

/// Keep one hash per media-time hop. Prefer an active hash, then the longer
/// uninterrupted recording. Input order breaks ties so existing data is stable.
List<FingerprintSegment> mergeFingerprintSegments(
  Iterable<FingerprintSegment> segments, {
  required int startMs,
  required int endMs,
}) {
  if (endMs <= startMs) return [];
  final slots = List<(FingerprintSegment, int)?>.filled(((endMs - startMs) / skipAudioFrameMs).ceil(), null);
  for (final segment in segments) {
    if (segment.frames.length != segment.activeFlags.length) continue;
    final firstSlot = ((segment.startMs - startMs + 0.5) / skipAudioFrameMs).floor();
    for (var i = math.max(0, -firstSlot); i < segment.frames.length && firstSlot + i < slots.length; i++) {
      final time = segment.timeAt(i);
      if (time < startMs || time >= endMs || segment.activeFlags[i] > 1) continue;
      final current = slots[firstSlot + i];
      if (current != null) {
        final (other, index) = current;
        final quality = segment.activeFlags[i].compareTo(other.activeFlags[index]);
        if (quality < 0 || (quality == 0 && segment.frames.length <= other.frames.length)) continue;
      }
      slots[firstSlot + i] = (segment, i);
    }
  }

  final result = <FingerprintSegment>[];
  var index = 0;
  while (index < slots.length) {
    final first = slots[index];
    if (first == null) {
      index++;
      continue;
    }
    final start = index;
    while (index < slots.length &&
        slots[index] != null &&
        first.$1.timeAt(first.$2) + ((index - start) * skipAudioFrameMs).round() < endMs) {
      index++;
    }
    final length = index - start;
    final frames = Uint32List(length);
    final flags = Uint8List(length);
    for (var i = 0; i < length; i++) {
      final (segment, frame) = slots[start + i]!;
      frames[i] = segment.frames[frame];
      flags[i] = segment.activeFlags[frame];
    }
    result.add(FingerprintSegment(startMs: first.$1.timeAt(first.$2), frames: frames, activeFlags: flags));
  }
  return result;
}

/// A streaming spectral-difference hash. PCM is kept only long enough to
/// interpolate samples and form the next FFT window.
class SkipAudioFingerprinter {
  static final _window = List.generate(
    skipAudioWindowSize,
    (i) => 0.5 * (1 - math.cos(2 * math.pi * i / (skipAudioWindowSize - 1))),
  );
  static final _bandStarts = List.generate(
    34,
    (i) => (300 * math.pow(10, i / 33) * skipAudioWindowSize / skipAudioTargetSampleRateHz).round(),
  );
  static final _fftCos = List.generate(
    skipAudioWindowSize ~/ 2,
    (i) => math.cos(2 * math.pi * i / skipAudioWindowSize),
  );
  static final _fftSin = List.generate(
    skipAudioWindowSize ~/ 2,
    (i) => -math.sin(2 * math.pi * i / skipAudioWindowSize),
  );

  final _complete = <FingerprintSegment>[];
  final _frames = <int>[];
  final _active = <int>[];
  final _samples = <double>[];
  final _real = Float64List(skipAudioWindowSize);
  final _imaginary = Float64List(skipAudioWindowSize);
  List<double>? _previousBands;
  double? _expectedMs;
  int? _rate;
  int _startMs = 0;
  int _consumed = 0;
  int _inputCount = 0;
  int _resampledCount = 0;
  int _lastSample = 0;

  int get frameCount => _complete.fold(_frames.length, (total, segment) => total + segment.frames.length);

  void add(AudioPcmChunk chunk) {
    if (chunk.samples.isEmpty || chunk.sampleRateHz <= 0 || chunk.mediaStartMs < 0) return;
    final expected = _expectedMs;
    if (chunk.discontinuity ||
        _rate != chunk.sampleRateHz ||
        expected == null ||
        (chunk.mediaStartMs - expected).abs() > 250) {
      interrupt();
      _startMs = chunk.mediaStartMs;
      _rate = chunk.sampleRateHz;
    }
    final rate = chunk.sampleRateHz;
    _expectedMs = (_expectedMs ?? chunk.mediaStartMs) + chunk.samples.length * 1000 / rate;
    final lastInput = _inputCount + chunk.samples.length - 1;
    while (true) {
      final position = _resampledCount * rate;
      final first = position ~/ skipAudioTargetSampleRateHz;
      final fraction = position % skipAudioTargetSampleRateHz;
      final second = first + (fraction == 0 ? 0 : 1);
      if (second > lastInput) break;
      final a = first < _inputCount ? _lastSample : chunk.samples[first - _inputCount];
      final b = second < _inputCount ? _lastSample : chunk.samples[second - _inputCount];
      _samples.add(a + (b - a) * fraction / skipAudioTargetSampleRateHz);
      _resampledCount++;
    }
    _inputCount = lastInput + 1;
    _lastSample = chunk.samples.last;
    while (_samples.length - _consumed >= skipAudioWindowSize) {
      _fingerprintWindow();
      _consumed += skipAudioHopSize;
    }
    if (_consumed > 0) {
      _samples.removeRange(0, _consumed);
      _consumed = 0;
    }
  }

  void interrupt() {
    if (_frames.isNotEmpty) _complete.add(_snapshot());
    _frames.clear();
    _active.clear();
    _samples.clear();
    _previousBands = null;
    _expectedMs = null;
    _rate = null;
    _inputCount = 0;
    _resampledCount = 0;
    _consumed = 0;
  }

  FingerprintSegment _snapshot() => FingerprintSegment(
    startMs: _startMs,
    frames: Uint32List.fromList(_frames),
    activeFlags: Uint8List.fromList(_active),
  );

  List<FingerprintSegment> get segments => [..._complete, if (_frames.isNotEmpty) _snapshot()];

  void _fingerprintWindow() {
    var sumSquares = 0.0;
    for (var i = 0; i < skipAudioWindowSize; i++) {
      final value = _samples[_consumed + i] / 32768;
      sumSquares += value * value;
      _real[i] = value * _window[i];
      _imaginary[i] = 0;
    }
    _fft();
    final bands = List.generate(33, (band) {
      var power = 0.0;
      for (var i = _bandStarts[band]; i < _bandStarts[band + 1]; i++) {
        power += _real[i] * _real[i] + _imaginary[i] * _imaginary[i];
      }
      return math.log(power + 1e-8);
    });
    final previous = _previousBands;
    final active = previous != null && sumSquares / skipAudioWindowSize >= 0.000004;
    var hash = 0;
    if (active) {
      for (var band = 0; band < 32; band++) {
        if (bands[band] - bands[band + 1] > previous[band] - previous[band + 1]) hash |= 1 << band;
      }
    }
    _frames.add(hash);
    _active.add(active ? 1 : 0);
    _previousBands = bands;
  }

  void _fft() {
    final n = skipAudioWindowSize;
    for (int i = 1, j = 0; i < n; i++) {
      var bit = n >> 1;
      for (; (j & bit) != 0; bit >>= 1) {
        j ^= bit;
      }
      j ^= bit;
      if (i < j) {
        final swap = _real[i];
        _real[i] = _real[j];
        _real[j] = swap;
      }
    }
    for (var size = 2; size <= n; size *= 2) {
      final half = size ~/ 2;
      for (var block = 0; block < n; block += size) {
        for (var i = 0; i < half; i++) {
          final k = i * (n ~/ size);
          final a = block + i;
          final b = a + half;
          final re = _real[b] * _fftCos[k] - _imaginary[b] * _fftSin[k];
          final im = _real[b] * _fftSin[k] + _imaginary[b] * _fftCos[k];
          _real[b] = _real[a] - re;
          _imaginary[b] = _imaginary[a] - im;
          _real[a] += re;
          _imaginary[a] += im;
        }
      }
    }
  }
}

String encodeUint32Frames(Uint32List frames) {
  final bytes = ByteData(frames.length * 4);
  for (var i = 0; i < frames.length; i++) {
    bytes.setUint32(i * 4, frames[i], Endian.little);
  }
  return base64Encode(bytes.buffer.asUint8List());
}

Uint32List decodeUint32Frames(String encoded) {
  final bytes = ByteData.sublistView(base64Decode(encoded));
  if (bytes.lengthInBytes % 4 != 0) throw const FormatException('Misaligned fingerprint frames');
  return Uint32List.fromList(List.generate(bytes.lengthInBytes ~/ 4, (i) => bytes.getUint32(i * 4, Endian.little)));
}

String encodeFingerprintSegments(List<FingerprintSegment> segments) => jsonEncode([
  for (final segment in segments)
    [segment.startMs, encodeUint32Frames(segment.frames), base64Encode(segment.activeFlags)],
]);

List<FingerprintSegment> decodeFingerprintSegments(String encoded) {
  final data = jsonDecode(encoded);
  if (data is! List) throw const FormatException('Invalid fingerprint segments');
  return [for (final row in data) _decodeSegment(row)];
}

FingerprintSegment _decodeSegment(Object? row) {
  if (row is! List || row.length != 3 || row[0] is! int || row[1] is! String || row[2] is! String) {
    throw const FormatException('Invalid fingerprint segment');
  }
  final frames = decodeUint32Frames(row[1] as String);
  final flags = base64Decode(row[2] as String);
  if (frames.length != flags.length) throw const FormatException('Missing fingerprint flags');
  return FingerprintSegment(startMs: row[0] as int, frames: frames, activeFlags: flags);
}
