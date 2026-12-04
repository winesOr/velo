import 'package:flutter_test/flutter_test.dart';
import 'package:plezy/i18n/strings.g.dart';
import 'package:plezy/media/media_version.dart';
import 'package:plezy/utils/download_version_utils.dart';
import 'package:plezy/utils/download_utils.dart';

void main() {
  setUpAll(() => LocaleSettings.setLocaleSync(AppLocale.en));

  test('the initial queue and saved rule capture the same selected edition', () {
    const selected = MediaVersion(id: 'selected', name: 'Extended', videoResolution: '1080', videoCodec: 'h264');
    final config = DownloadVersionConfig.forVersion(selected, 1);
    expect(config.acceptedSignatures, {selected.signature});
    expect(config.preference!.versionId, selected.id);
    expect(config.preference!.signature, selected.signature);
    expect(config.preference!.name, selected.name);
    expect(config.preference!.index, config.mediaIndex);
  });

  test('episode count validation returns a localized message for invalid input', () {
    expect(validateEpisodeCountInput('', allowZero: false), t.downloads.invalidEpisodeCount);
    expect(validateEpisodeCountInput('0', allowZero: false), t.downloads.invalidEpisodeCount);
    expect(validateEpisodeCountInput('not-a-number', allowZero: true), t.downloads.invalidEpisodeCount);
  });

  test('episode count validation accepts zero only when requested', () {
    expect(validateEpisodeCountInput('0', allowZero: true), isNull);
    expect(validateEpisodeCountInput('12', allowZero: false), isNull);
  });
}
