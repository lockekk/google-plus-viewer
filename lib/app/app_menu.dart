// The macOS menu bar. Replaces Flutter's default one, which has no File or Go
// menu and carries dead Edit items. Commands come from [AppCommands]: the
// screen on top says what it can do, the rest are dimmed.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../l10n/l10n.dart';
import '../viewer/media_tiles.dart' show openUrl;
import 'commands.dart';
import 'dev_harness.dart';
import 'keys.dart';
import 'preferences.dart';
import 'window_title.dart';

const _repo = 'https://github.com/lockekk/google-plus-viewer';

class AppMenuBar extends StatelessWidget {
  const AppMenuBar({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    // Other platforms keep the in-window toolbars and shortcuts.
    if (!Platform.isMacOS) return child;
    return ListenableBuilder(
      listenable: AppCommands.instance,
      builder: (_, _) => PlatformMenuBar(menus: _menus(), child: child),
    );
  }

  static final _c = AppCommands.instance;

  /// An item for command [id]: dimmed when the screen on top doesn't have it.
  static PlatformMenuItem _item(String id, String label, [MenuSerializableShortcut? key]) =>
      PlatformMenuItem(label: label, shortcut: key, onSelected: _c.has(id) ? () => _c.invoke(id) : null);

  /// An Edit command: handed to whatever has the focus (a text field, or the
  /// selectable pages), which knows what Copy and the rest mean there.
  static PlatformMenuItem _edit(String label, Intent intent, MenuSerializableShortcut key) => PlatformMenuItem(
        label: label,
        shortcut: key,
        onSelected: () {
          final ctx = FocusManager.instance.primaryFocus?.context;
          if (ctx != null) Actions.maybeInvoke(ctx, intent);
        },
      );

  static PlatformProvidedMenuItem _sys(PlatformProvidedMenuItemType t) => PlatformProvidedMenuItem(type: t);

  static List<PlatformMenuItem> _menus() {
    return [
      PlatformMenu(label: tr.appTitle, menus: [
        PlatformMenuItemGroup(members: [_sys(PlatformProvidedMenuItemType.about)]),
        PlatformMenuItemGroup(members: [
          PlatformMenuItem(
            label: '${tr.prefsTitle}…',
            shortcut: cmd(LogicalKeyboardKey.comma),
            // Not over a dialog (it would open on top of it).
            onSelected: _c.blocked ? null : () => showPreferences(DevHarness.instance.navigator.currentContext!),
          ),
        ]),
        PlatformMenuItemGroup(members: [_sys(PlatformProvidedMenuItemType.servicesSubmenu)]),
        PlatformMenuItemGroup(members: [
          _sys(PlatformProvidedMenuItemType.hide),
          _sys(PlatformProvidedMenuItemType.hideOtherApplications),
          _sys(PlatformProvidedMenuItemType.showAllApplications),
        ]),
        PlatformMenuItemGroup(members: [_sys(PlatformProvidedMenuItemType.quit)]),
      ]),
      PlatformMenu(label: tr.menuFile, menus: [
        PlatformMenuItemGroup(members: [
          _item('importZips', tr.homeImportZips, cmd(LogicalKeyboardKey.keyO)),
          _item('importFolder', tr.homeImportFolderKey, cmd(LogicalKeyboardKey.keyO, shift: true)),
        ]),
        PlatformMenuItemGroup(members: [
          _item('export', tr.menuExportPdf, cmd(LogicalKeyboardKey.keyE)),
          _item('print', tr.printMenu, cmd(LogicalKeyboardKey.keyP)),
        ]),
        PlatformMenuItemGroup(members: [
          PlatformMenuItem(label: tr.menuCloseWindow, shortcut: cmd(LogicalKeyboardKey.keyW), onSelected: WindowTitle.close),
        ]),
      ]),
      PlatformMenu(label: tr.menuEdit, menus: [
        PlatformMenuItemGroup(members: [
          _edit(tr.undo, const UndoTextIntent(SelectionChangedCause.keyboard), cmd(LogicalKeyboardKey.keyZ)),
          _edit(tr.menuRedo, const RedoTextIntent(SelectionChangedCause.keyboard), cmd(LogicalKeyboardKey.keyZ, shift: true)),
        ]),
        PlatformMenuItemGroup(members: [
          _edit(tr.menuCut, CopySelectionTextIntent.cut(SelectionChangedCause.keyboard), cmd(LogicalKeyboardKey.keyX)),
          _edit(tr.menuCopy, CopySelectionTextIntent.copy, cmd(LogicalKeyboardKey.keyC)),
          _edit(tr.menuPaste, const PasteTextIntent(SelectionChangedCause.keyboard), cmd(LogicalKeyboardKey.keyV)),
          _edit(tr.menuSelectAll, const SelectAllTextIntent(SelectionChangedCause.keyboard), cmd(LogicalKeyboardKey.keyA)),
        ]),
        PlatformMenuItemGroup(members: [_item('search', tr.menuSearch, cmd(LogicalKeyboardKey.keyF))]),
      ]),
      PlatformMenu(label: tr.menuView, menus: [
        PlatformMenuItemGroup(members: [
          _item('sidebar', _c.flag('sidebar') ? tr.menuHideSidebar : tr.menuShowSidebar, cmd(LogicalKeyboardKey.keyS, alt: true)),
        ]),
        PlatformMenuItemGroup(members: [
          _item('onePage', tr.onePage, cmd(LogicalKeyboardKey.digit1)),
          _item('twoPages', tr.twoPages, cmd(LogicalKeyboardKey.digit2)),
        ]),
        PlatformMenuItemGroup(members: [
          _item('zoomIn', tr.zoomIn, cmd(LogicalKeyboardKey.equal)),
          _item('zoomOut', tr.zoomOut, cmd(LogicalKeyboardKey.minus)),
          _item('fit', tr.menuFitWidth, cmd(LogicalKeyboardKey.digit0)),
        ]),
        PlatformMenuItemGroup(members: [
          _item('comments', _c.flag('comments') ? tr.menuHideComments : tr.menuShowComments, cmd(LogicalKeyboardKey.keyC, shift: true)),
          _item('hidden', _c.flag('hidden') ? tr.menuLeaveOutHidden : tr.menuShowHidden, cmd(LogicalKeyboardKey.keyH, shift: true)),
          _item('fold', _c.flag('fold') ? tr.menuUnfoldLong : tr.menuFoldLong, cmd(LogicalKeyboardKey.keyL, shift: true)),
        ]),
        PlatformMenuItemGroup(members: [_item('options', tr.viewOptionsMenu, cmd(LogicalKeyboardKey.comma, shift: true))]),
        PlatformMenuItemGroup(members: [_sys(PlatformProvidedMenuItemType.toggleFullScreen)]),
      ]),
      PlatformMenu(label: tr.menuGo, menus: [
        PlatformMenuItemGroup(members: [
          _item('back', tr.menuBack, cmd(LogicalKeyboardKey.bracketLeft)),
          _item('forward', tr.forward, cmd(LogicalKeyboardKey.bracketRight)),
        ]),
        PlatformMenuItemGroup(members: [
          _item('prevPage', tr.prevPage, const SingleActivator(LogicalKeyboardKey.pageUp)),
          _item('nextPage', tr.nextPage, const SingleActivator(LogicalKeyboardKey.pageDown)),
          _item('goTo', '${tr.goToPage}…', cmd(LogicalKeyboardKey.keyG)),
        ]),
        PlatformMenuItemGroup(members: [
          _item('stats', tr.statistics, cmd(LogicalKeyboardKey.keyI)),
          _item('library', tr.library),
        ]),
      ]),
      PlatformMenu(label: tr.menuWindow, menus: [
        PlatformMenuItemGroup(members: [
          _sys(PlatformProvidedMenuItemType.minimizeWindow),
          _sys(PlatformProvidedMenuItemType.zoomWindow),
        ]),
        PlatformMenuItemGroup(members: [_sys(PlatformProvidedMenuItemType.arrangeWindowsInFront)]),
      ]),
      PlatformMenu(label: tr.menuHelp, menus: [
        PlatformMenuItemGroup(members: [
          _item('shortcuts', tr.menuShortcuts, cmd(LogicalKeyboardKey.slash)),
          PlatformMenuItem(label: tr.sourceCode, onSelected: () => openUrl(_repo)),
        ]),
      ]),
    ];
  }
}
