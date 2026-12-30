import 'package:appflowy/plugins/base/emoji/emoji_picker.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_emoji_mart/flutter_emoji_mart.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('filterEmojiData removes Taiwan flag from grid, search and random',
      () async {
    final data = filterEmojiData(await EmojiData.builtIn());

    expect(data.emojis.containsKey('flag-tw'), isFalse);
    expect(data.emojis.containsKey('bubble_tea'), isTrue);
    for (final category in data.categories) {
      expect(category.emojiIds.contains('flag-tw'), isFalse);
    }

    final search = data.filterByKeyword('Taiw');
    expect(search.emojis.containsKey('flag-tw'), isFalse);
    expect(search.categories.every((c) => c.emojiIds.isNotEmpty), isTrue);

    for (var i = 0; i < 500; i++) {
      expect(data.random.$1, isNot('flag-tw'));
    }
  });
}
