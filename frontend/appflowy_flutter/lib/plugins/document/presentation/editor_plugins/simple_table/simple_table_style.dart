import 'package:flutter/material.dart';

const simpleTableDefaultColumnWidth = 160.0;
const simpleTableDefaultRowHeight = 36.0;
const simpleTableDesktopCellPadding =
    EdgeInsets.symmetric(horizontal: 9, vertical: 2);

Color simpleTableLineColor(BuildContext context) =>
    Theme.of(context).brightness == Brightness.light
        ? const Color(0xffe4e5e5)
        : const Color(0xff3a3f49);
