import 'package:easy_localization/easy_localization.dart';
// ignore: implementation_imports
import 'package:easy_localization/src/easy_localization_controller.dart';
import 'package:flutter/widgets.dart';

class PhoneChineseAssetLoader extends RootBundleAssetLoader {
  const PhoneChineseAssetLoader();

  @override
  Future<Map<String, dynamic>?> load(String path, Locale locale) async {
    if (locale != const Locale('zh', 'CN')) return null;
    return super.load('assets/phone_translations', locale);
  }
}

class EasyLocalizationService {
  EasyLocalizationService();

  late EasyLocalizationController? controller;

  String getFallbackTranslation(String token) {
    final translations = controller?.fallbackTranslations;

    return translations?.get(token).toString() ?? '';
  }

  String getTranslation(String token) {
    final translations = controller?.translations;

    return translations?.get(token).toString() ?? '';
  }

  void init(BuildContext context) {
    controller = EasyLocalization.of(context)?.delegate.localizationController;
  }
}
