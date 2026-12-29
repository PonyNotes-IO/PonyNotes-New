import 'package:flowy_infra_ui/flowy_infra_ui.dart';
import 'package:flutter/cupertino.dart' show CupertinoSwitch;
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _key = 'document.showBacklinks';
final _visibility = _Visibility();

class _Visibility extends ValueNotifier<bool> {
  _Visibility() : super(false) {
    _prefs.then((prefs) => value = prefs.getBool(_key) ?? false);
  }

  final _prefs = SharedPreferences.getInstance();

  Future<void> update(bool show) async {
    final prefs = await _prefs;
    value = show;
    await prefs.setBool(_key, show);
  }
}

class BacklinkVisibility extends StatelessWidget {
  const BacklinkVisibility({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
        valueListenable: _visibility,
        child: child,
        builder: (_, visible, panel) => visible ? panel! : const SizedBox.shrink(),
      );
}

class BacklinkVisibilityAction extends StatelessWidget {
  const BacklinkVisibilityAction({super.key});

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
        valueListenable: _visibility,
        builder: (context, visible, _) => Container(
          height: 34,
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: FlowyButton(
            margin: const EdgeInsets.symmetric(horizontal: 6),
            leftIcon: const Icon(Icons.link, size: 16),
            iconPadding: 10,
            text: FlowyText(
              Localizations.localeOf(context).languageCode == 'zh'
                  ? '双链笔记'
                  : 'Backlinks',
              figmaLineHeight: 18,
            ),
            onTap: () => _visibility.update(!visible),
            rightIcon: Container(
              width: 30,
              height: 20,
              margin: const EdgeInsets.only(right: 6),
              child: FittedBox(
                fit: BoxFit.fill,
                child: CupertinoSwitch(
                  value: visible,
                  activeTrackColor: Theme.of(context).colorScheme.primary,
                  onChanged: _visibility.update,
                ),
              ),
            ),
          ),
        ),
      );
}
