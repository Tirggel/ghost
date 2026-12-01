// ---------------------------------------------------------------------------
// app_markdown_styles.dart — Markdown-Darstellung für den dunklen Ghost-Theme
//
// Warum dieses File existiert:
//
// `flutter_markdown_plus` ist gegen `package:flutter/material.dart` gebaut,
// Ghost selbst nutzt `package:material_ui`. Beide Libraries bringen eigene
// `Theme`/`ThemeData`-Klassen mit, d.h. `Theme.of(context)` im Markdown-Package
// findet den Ghost-Theme *nicht* und fällt auf `ThemeData.fallback()` zurück –
// ein helles Default-Theme. Folge: Fließtext war explizit weiß gesetzt, alles
// andere (Bullets, Tabellen-Rahmen/-Text, Überschriften, Links, Blockquotes)
// kam aus dem hellen Fallback und war auf dem dunklen Bubble unsichtbar.
//
// Deshalb werden hier alle Theme-abhängigen Markdown-Styles explizit gesetzt.
// ---------------------------------------------------------------------------

import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/constants.dart';

class AppMarkdownStyles {
  const AppMarkdownStyles._();

  /// StyleSheet für Chat-/Assistant-Nachrichten (dunkler Hintergrund).
  static MarkdownStyleSheet chat({
    Color textColor = AppColors.textMain,
    double fontSize = 15,
  }) {
    final headingStyle = TextStyle(
      color: textColor,
      fontWeight: FontWeight.w700,
      height: 1.35,
    );

    return MarkdownStyleSheet(
      p: TextStyle(color: textColor, height: 1.6, fontSize: fontSize),
      a: const TextStyle(
        color: AppColors.textMain,
        decoration: TextDecoration.underline,
        decorationColor: AppColors.textDim,
      ),
      em: const TextStyle(fontStyle: FontStyle.italic),
      strong: const TextStyle(fontWeight: FontWeight.w700),
      del: const TextStyle(decoration: TextDecoration.lineThrough),
      h1: headingStyle.copyWith(fontSize: fontSize + 9),
      h2: headingStyle.copyWith(fontSize: fontSize + 6),
      h3: headingStyle.copyWith(fontSize: fontSize + 3),
      h4: headingStyle.copyWith(fontSize: fontSize + 1),
      h5: headingStyle.copyWith(fontSize: fontSize),
      h6: headingStyle.copyWith(fontSize: fontSize - 1),
      blockSpacing: 10,
      listIndent: 22,
      // Listen-Marker rendert das Package als eigenes Text-Widget; sie erben
      // den Absatz-Stil nicht.
      listBullet: TextStyle(
        color: textColor,
        fontSize: fontSize,
        height: 1.6,
      ),
      listBulletPadding: const EdgeInsets.only(right: 6),
      code: const TextStyle(
        backgroundColor: AppColors.surface,
        color: AppColors.primary,
        fontFamily: 'monospace',
      ),
      // Codeblöcke werden von CodeElementBuilder gerendert.
      codeblockDecoration: const BoxDecoration(),
      blockquote: const TextStyle(color: AppColors.textDim, height: 1.6),
      blockquotePadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      blockquoteDecoration: const BoxDecoration(
        border: Border(left: BorderSide(color: AppColors.surfaceLight, width: 3)),
      ),
      checkbox: const TextStyle(color: AppColors.textDim),
      horizontalRuleDecoration: const BoxDecoration(
        border: Border(top: BorderSide(color: AppColors.surfaceLight)),
      ),
      tableHead: TextStyle(
        color: textColor,
        fontWeight: FontWeight.w700,
        fontSize: fontSize - 2,
        height: 1.4,
      ),
      tableBody: TextStyle(
        color: textColor,
        fontSize: fontSize - 2,
        height: 1.4,
      ),
      tableHeadAlign: TextAlign.left,
      tablePadding: const EdgeInsets.only(bottom: 12),
      tableBorder: TableBorder.all(
        color: AppColors.textDim.withValues(alpha: 0.3),
      ),
      tableColumnWidth: const FlexColumnWidth(),
      tableCellsPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      tableCellsDecoration: const BoxDecoration(),
      tableHeadCellsDecoration: const BoxDecoration(color: AppColors.surface),
    );
  }
}
