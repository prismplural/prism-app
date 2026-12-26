import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_colorpicker/flutter_colorpicker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import 'package:prism_plurality/core/clipboard/app_clipboard.dart';
import 'package:prism_plurality/core/diagnostics/add_member_perf_log.dart';
import 'package:prism_plurality/core/database/database_providers.dart';
import 'package:prism_plurality/core/services/media/media_providers.dart';
import 'package:prism_plurality/data/repositories/drift_media_attachment_repository.dart';
import 'package:prism_plurality/features/members/services/bio_image_importer.dart';
import 'package:prism_plurality/domain/models/custom_field.dart';
import 'package:prism_plurality/domain/models/member.dart';
import 'package:prism_plurality/features/members/providers/members_providers.dart';
import 'package:prism_plurality/features/members/utils/birthday.dart';
import 'package:prism_plurality/features/members/utils/proxy_tag.dart';
import 'package:prism_plurality/core/database/daos/pk_mapping_state_dao.dart';
import 'package:prism_plurality/core/database/database_provider.dart';
import 'package:prism_plurality/features/pluralkit/models/pk_models.dart';
import 'package:prism_plurality/features/pluralkit/models/pk_sync_config.dart';
import 'package:prism_plurality/features/pluralkit/providers/pluralkit_providers.dart';
import 'package:prism_plurality/features/pluralkit/services/pk_mapping_applier.dart';
import 'package:prism_plurality/features/pluralkit/services/pk_push_service.dart';
import 'package:prism_plurality/features/pluralkit/services/pk_sync_event_bus.dart';
import 'package:prism_plurality/features/pluralkit/utils/pk_link_utils.dart';
import 'package:prism_plurality/features/pluralkit/views/pk_link_management_screen.dart';
import 'package:prism_plurality/features/pluralkit/widgets/pk_push_new_member_dialog.dart';
import 'package:prism_plurality/shared/widgets/member_search_sheet.dart';
import 'package:prism_plurality/shared/widgets/prism_section_card.dart';
import 'package:prism_plurality/shared/theme/app_colors.dart';
import 'package:prism_plurality/shared/theme/app_icons.dart';
import 'package:prism_plurality/shared/theme/prism_tokens.dart';
import 'package:prism_plurality/shared/widgets/prism_glass_icon_button.dart';
import 'package:prism_plurality/shared/widgets/prism_settings_row.dart';
import 'package:prism_plurality/shared/widgets/prism_sheet.dart';
import 'package:prism_plurality/shared/widgets/prism_toast.dart';
import 'package:prism_plurality/features/settings/providers/terminology_provider.dart';
import 'package:prism_plurality/shared/utils/avatar_image_picker.dart';
import 'package:prism_plurality/shared/utils/haptics.dart';
import 'package:prism_plurality/shared/widgets/prism_segmented_control.dart';
import 'package:prism_plurality/shared/widgets/prism_switch_row.dart';
import 'package:prism_plurality/shared/widgets/prism_emoji_picker.dart';
import 'package:prism_plurality/shared/widgets/prism_field_icon_button.dart';
import 'package:prism_plurality/shared/widgets/prism_button.dart';
import 'package:prism_plurality/shared/widgets/prism_dialog.dart';
import 'package:prism_plurality/shared/widgets/prism_picker_text_field_row.dart';
import 'package:prism_plurality/shared/widgets/prism_text_field.dart';
import 'package:prism_plurality/shared/widgets/prism_date_picker.dart';
import 'package:prism_plurality/features/members/providers/bio_image_providers.dart';
import 'package:prism_plurality/features/members/providers/custom_fields_providers.dart';
import 'package:prism_plurality/features/members/services/bio_image_processor.dart';
import 'package:prism_plurality/features/members/services/remote_markdown_image_refs.dart';
import 'package:prism_plurality/features/members/widgets/custom_fields_editor.dart';
import 'package:prism_plurality/features/members/widgets/full_screen_markdown_editor_sheet.dart';
import 'package:prism_plurality/features/members/widgets/markdown_image_button.dart';
import 'package:prism_plurality/features/members/widgets/markdown_table_button.dart';
import 'package:prism_plurality/features/members/widgets/member_profile_header_editor.dart';
import 'package:prism_plurality/features/members/widgets/remote_markdown_image_import_prompt.dart';
import 'package:prism_plurality/shared/extensions/app_localizations_extension.dart';
import 'package:prism_plurality/shared/widgets/image_first_paste.dart';
import 'package:prism_plurality/shared/widgets/markdown_editing_controller.dart';
import 'package:prism_plurality/shared/widgets/member_mention_text_field.dart';
import 'package:prism_plurality/shared/widgets/prism_markdown_text.dart';
import 'package:prism_plurality/shared/widgets/unsaved_changes_guard.dart';
import 'package:uuid/uuid.dart';

enum _MemberEditTab { edit, style }

enum _MemberEditView { main, bio, proxyTags, customFields, customFieldLongText }

enum _AlwaysFrontingSessionAction { keepFronting, endFronting }

class _AlwaysFrontingSessionChoice {
  const _AlwaysFrontingSessionChoice({
    required this.action,
    this.sessionIdsToEnd,
  });

  final _AlwaysFrontingSessionAction action;
  final Set<String>? sessionIdsToEnd;

  bool get shouldEndFronting =>
      action == _AlwaysFrontingSessionAction.endFronting;
}

/// A modal sheet for creating or editing a system member.
class AddEditMemberSheet extends ConsumerStatefulWidget {
  const AddEditMemberSheet({
    super.key,
    this.member,
    this.scrollController,
    this.controller,
    this.embedded = false,
    this.onCancel,
    this.onSaved,
  });

  final Member? member;
  final ScrollController? scrollController;
  final AddEditMemberSheetController? controller;
  final bool embedded;
  final VoidCallback? onCancel;
  final ValueChanged<bool>? onSaved;

  bool get isEditing => member != null;

  @override
  ConsumerState<AddEditMemberSheet> createState() => _AddEditMemberSheetState();
}

class AddEditMemberSheetController {
  _AddEditMemberSheetState? _state;

  bool get hasUnsavedChanges => _state?._hasUnsavedChanges ?? false;

  Future<bool> confirmDiscardIfNeeded() async {
    final state = _state;
    if (state == null || !state.mounted) return true;
    return state._confirmDiscardIfNeeded();
  }

  void _attach(_AddEditMemberSheetState state) {
    _state = state;
  }

  void _detach(_AddEditMemberSheetState state) {
    if (identical(_state, state)) {
      _state = null;
    }
  }
}

class _AddEditMemberSheetState extends ConsumerState<AddEditMemberSheet>
    with SingleTickerProviderStateMixin {
  final _formKey = GlobalKey<FormState>();
  late final String _memberId;

  late final TextEditingController _nameController;
  late final TextEditingController _pronounsController;
  late final MarkdownEditingController _bioController;
  late final TextEditingController _emojiController;
  late final TextEditingController _ageController;
  late final TextEditingController _colorHexController;
  late final TextEditingController _nameStyleColorHexController;
  late final TextEditingController _displayNameController;
  late final TextEditingController _pluralkitDisplayNameController;
  late final CustomFieldsEditorController _customFieldsEditorController;
  late final ScrollController _mainScrollController;
  final List<_ProxyTagDraft> _proxyTagDrafts = [];
  late final FocusNode _bioFocusNode;
  late final ScrollController _bioScrollController;
  final GlobalKey<MarkdownImageButtonState> _bioImageButtonKey = GlobalKey();
  final String _bioEditSessionId = const Uuid().v4();
  late final bool _ownsMainScrollController;
  final GlobalKey<MarkdownImageButtonState> _customFieldLongTextImageButtonKey =
      GlobalKey();

  bool _isAdmin = false;
  bool _markdownEnabled = true;
  bool _customColorEnabled = false;
  bool _isAlwaysFronting = false;
  Uint8List? _avatarImageData;
  late MemberProfileHeaderSource _profileHeaderSource;
  late MemberProfileHeaderLayout _profileHeaderLayout;
  bool _profileHeaderVisible = true;
  late MemberNameFont _nameStyleFont;
  bool _nameStyleBold = true;
  bool _nameStyleItalic = false;
  late MemberNameColorMode _nameStyleColorMode;
  String? _nameStyleColorHex;
  Uint8List? _profileHeaderImageData;
  bool _saving = false;
  bool _saved = false;
  bool _showBioPreview = false;
  bool _bioEditorOpened = false;
  bool _showCustomFieldLongTextPreview = false;
  bool _proxyTagsOpened = false;
  bool _customFieldsOpened = false;
  _MemberEditTab _tab = _MemberEditTab.edit;
  _MemberEditView _view = _MemberEditView.main;
  late final ScrollController _proxyTagsScrollController;
  late final ScrollController _customFieldsScrollController;
  late final ScrollController _customFieldLongTextScrollController;
  late final AnimationController _viewAnimationController;
  late final Animation<double> _viewAnimation;
  // Animation source view; `_view` is the destination. Both drive the
  // per-child offsets in `_offsetFor`.
  _MemberEditView _viewFrom = _MemberEditView.main;
  // Edge swipe-back in progress; finger drives the controller directly.
  bool _swiping = false;
  CustomField? _customFieldLongTextField;
  TextEditingController? _customFieldLongTextController;
  FocusNode? _customFieldLongTextFocusNode;
  String _customFieldLongTextEditSessionId = const Uuid().v4();
  late final String _initialName;
  late final String _initialPronouns;
  late final String _initialBio;
  late final String _initialEmoji;
  late final String _initialAge;
  late final String _initialColorHex;
  late final String _initialNameStyleColorHex;
  late final String _initialDisplayName;
  late final String _initialPluralKitDisplayName;
  late final String? _initialProxyTagsJson;
  late final bool _initialIsAdmin;
  late final bool _initialMarkdownEnabled;
  late final bool _initialCustomColorEnabled;
  late final bool _initialIsAlwaysFronting;
  late final Uint8List? _initialAvatarImageData;
  late final MemberProfileHeaderSource _initialProfileHeaderSource;
  late final MemberProfileHeaderLayout _initialProfileHeaderLayout;
  late final bool _initialProfileHeaderVisible;
  late final MemberNameFont _initialNameStyleFont;
  late final bool _initialNameStyleBold;
  late final bool _initialNameStyleItalic;
  late final MemberNameColorMode _initialNameStyleColorMode;
  late final String? _initialNameStyleColorHexValue;
  late final Uint8List? _initialProfileHeaderImageData;
  late final DateTime? _initialBirthday;
  late final bool _initialBirthdayHideYear;

  /// Parsed birthday (null when unset). When [_birthdayHideYear] is true the
  /// year is irrelevant for display; the wire format will substitute the PK
  /// `0004` sentinel on save.
  DateTime? _birthday;
  bool _birthdayHideYear = false;

  late DateTime _createdAt;
  late final DateTime _initialCreatedAt;

  bool get _isDirty =>
      _nameController.text != _initialName ||
      _pronounsController.text != _initialPronouns ||
      _bioController.text != _initialBio ||
      _emojiController.text != _initialEmoji ||
      _ageController.text != _initialAge ||
      _colorHexController.text != _initialColorHex ||
      _nameStyleColorHexController.text != _initialNameStyleColorHex ||
      _displayNameController.text != _initialDisplayName ||
      _pluralkitDisplayNameController.text != _initialPluralKitDisplayName ||
      _proxyTagsJson() != _initialProxyTagsJson ||
      _isAdmin != _initialIsAdmin ||
      _markdownEnabled != _initialMarkdownEnabled ||
      _customColorEnabled != _initialCustomColorEnabled ||
      _isAlwaysFronting != _initialIsAlwaysFronting ||
      !_bytesEqual(_avatarImageData, _initialAvatarImageData) ||
      _profileHeaderSource != _initialProfileHeaderSource ||
      _profileHeaderLayout != _initialProfileHeaderLayout ||
      _profileHeaderVisible != _initialProfileHeaderVisible ||
      _nameStyleFont != _initialNameStyleFont ||
      _nameStyleBold != _initialNameStyleBold ||
      _nameStyleItalic != _initialNameStyleItalic ||
      _nameStyleColorMode != _initialNameStyleColorMode ||
      _nameStyleColorHex != _initialNameStyleColorHexValue ||
      !_bytesEqual(_profileHeaderImageData, _initialProfileHeaderImageData) ||
      _birthday != _initialBirthday ||
      _birthdayHideYear != _initialBirthdayHideYear ||
      _createdAt != _initialCreatedAt ||
      _customFieldsEditorController.hasPendingChanges;

  bool get _hasStagedImages {
    try {
      if (_getBioProcessor().staged.isNotEmpty) return true;
    } catch (_) {}
    try {
      if (_getCustomFieldLongTextProcessor().staged.isNotEmpty) return true;
    } catch (_) {}
    return false;
  }

  bool get _hasUnsavedChanges => _isDirty || _hasStagedImages;

  void _discardStagedImages() {
    try {
      _getBioProcessor().discardStaged();
    } catch (_) {}
    try {
      _getCustomFieldLongTextProcessor().discardStaged();
    } catch (_) {}
  }

  void _handleCustomFieldsDirtyChanged() {
    if (!mounted) return;
    setState(() {});
  }

  bool get _showPluralKitDisplayNameField {
    final member = widget.member;
    if (member != null) {
      if (_hasText(member.pluralkitUuid) ||
          _hasText(member.pluralkitId) ||
          _hasText(member.pluralkitDisplayName)) {
        return true;
      }
    }
    // For new or unlinked members: show the field when PK push is on, so the
    // value can ride along with the auto-push that creates the PK member.
    // Pull-only is excluded — a local value would just be clobbered on first
    // pull, which would surprise the user.
    final pkState = ref.watch(pluralKitSyncProvider);
    if (!pkState.isConnected) return false;
    return ref.watch(pkSyncDirectionProvider).pushEnabled;
  }

  /// Whether the editor sheet's "PluralKit" section renders. Reads live
  /// state via memberByIdProvider so visibility tracks Resume / Exclude
  /// actions taken inside the sheet.
  bool get _showPluralKitSection {
    final original = widget.member;
    if (original != null) {
      final live =
          ref
              .watch(memberByIdProvider(original.id))
              .maybeWhen(data: (m) => m, orElse: () => null) ??
          original;
      if (_hasText(live.pluralkitUuid) ||
          _hasText(live.pluralkitId) ||
          live.pluralkitSyncIgnored) {
        return true;
      }
    }
    final pkState = ref.watch(pluralKitSyncProvider);
    if (!pkState.isConnected) return false;
    return ref.watch(pkSyncDirectionProvider).pushEnabled;
  }

  @override
  void initState() {
    super.initState();
    _memberId = widget.member?.id ?? const Uuid().v4();
    final m = widget.member;
    _nameController = TextEditingController(text: m?.name ?? '');
    _pronounsController = TextEditingController(text: m?.pronouns ?? '');
    _bioController = MarkdownEditingController(text: m?.bio ?? '');
    _emojiController = TextEditingController(text: m?.emoji ?? '❔');
    _ageController = TextEditingController(
      text: m?.age != null ? '${m!.age}' : '',
    );
    _colorHexController = TextEditingController(
      text: _normalizeColorHexForField(m?.customColorHex),
    );
    _nameStyleColorHexController = TextEditingController(
      text: _normalizeColorHexForField(m?.nameStyleColorHex),
    );
    _displayNameController = TextEditingController(text: m?.displayName ?? '');
    _pluralkitDisplayNameController = TextEditingController(
      text: m?.pluralkitDisplayName ?? '',
    );
    _customFieldsEditorController = CustomFieldsEditorController()
      ..addListener(_handleCustomFieldsDirtyChanged);
    _ownsMainScrollController = widget.scrollController == null;
    _mainScrollController = widget.scrollController ?? ScrollController();
    _bioFocusNode = FocusNode();
    _bioScrollController = ScrollController();
    _proxyTagsScrollController = ScrollController();
    _customFieldsScrollController = ScrollController();
    _customFieldLongTextScrollController = ScrollController();
    _viewAnimationController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 350),
    );
    _viewAnimation = CurvedAnimation(
      parent: _viewAnimationController,
      curve: Curves.easeInOutCubic,
    );
    _proxyTagDrafts
      ..clear()
      ..addAll(parseProxyTags(m?.proxyTagsJson).map(_ProxyTagDraft.fromTag));
    final parsedBirthday = parseBirthday(m?.birthday);
    _birthday = parsedBirthday;
    _birthdayHideYear =
        parsedBirthday != null && isBirthdayYearHidden(parsedBirthday);
    _isAdmin = m?.isAdmin ?? false;
    // Match the drift column default — new members get markdown on; existing
    // members reflect whatever they have on disk.
    _markdownEnabled = m?.markdownEnabled ?? true;
    _customColorEnabled = m?.customColorEnabled ?? false;
    _isAlwaysFronting = m?.isAlwaysFronting ?? false;
    _avatarImageData = m?.avatarImageData;
    _profileHeaderSource =
        m?.profileHeaderSource ?? MemberProfileHeaderSource.prism;
    _profileHeaderLayout =
        m?.profileHeaderLayout ?? MemberProfileHeaderLayout.compactBackground;
    _profileHeaderVisible = m?.profileHeaderVisible ?? true;
    _nameStyleFont = m?.nameStyleFont ?? MemberNameFont.standard;
    _nameStyleBold = m?.nameStyleBold ?? true;
    _nameStyleItalic = m?.nameStyleItalic ?? false;
    _nameStyleColorMode = m?.nameStyleColorMode ?? MemberNameColorMode.standard;
    _nameStyleColorHex = m?.nameStyleColorHex;
    _profileHeaderImageData = m?.profileHeaderImageData;
    _initialName = _nameController.text;
    _initialPronouns = _pronounsController.text;
    _initialBio = _bioController.text;
    _initialEmoji = _emojiController.text;
    _initialAge = _ageController.text;
    _initialColorHex = _colorHexController.text;
    _initialNameStyleColorHex = _nameStyleColorHexController.text;
    _initialDisplayName = _displayNameController.text;
    _initialPluralKitDisplayName = _pluralkitDisplayNameController.text;
    _initialProxyTagsJson = _proxyTagsJson();
    _initialIsAdmin = _isAdmin;
    _initialMarkdownEnabled = _markdownEnabled;
    _initialCustomColorEnabled = _customColorEnabled;
    _initialIsAlwaysFronting = _isAlwaysFronting;
    _initialAvatarImageData = _copyBytes(_avatarImageData);
    _initialProfileHeaderSource = _profileHeaderSource;
    _initialProfileHeaderLayout = _profileHeaderLayout;
    _initialProfileHeaderVisible = _profileHeaderVisible;
    _initialNameStyleFont = _nameStyleFont;
    _initialNameStyleBold = _nameStyleBold;
    _initialNameStyleItalic = _nameStyleItalic;
    _initialNameStyleColorMode = _nameStyleColorMode;
    _initialNameStyleColorHexValue = _nameStyleColorHex;
    _initialProfileHeaderImageData = _copyBytes(_profileHeaderImageData);
    _initialBirthday = _birthday;
    _initialBirthdayHideYear = _birthdayHideYear;
    _createdAt = widget.member?.createdAt ?? DateTime.now();
    _initialCreatedAt = _createdAt;
    widget.controller?._attach(this);
  }

  @override
  void didUpdateWidget(covariant AddEditMemberSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller == widget.controller) return;
    oldWidget.controller?._detach(this);
    widget.controller?._attach(this);
  }

  @override
  void dispose() {
    widget.controller?._detach(this);
    if (!widget.isEditing && !_saved) {
      ref
          .read(customFieldValueNotifierProvider.notifier)
          .deleteValuesForMember(_memberId);
    }
    _nameController.dispose();
    _pronounsController.dispose();
    _bioController.dispose();
    _bioFocusNode.dispose();
    _bioScrollController.dispose();
    _emojiController.dispose();
    _ageController.dispose();
    _colorHexController.dispose();
    _nameStyleColorHexController.dispose();
    _displayNameController.dispose();
    _pluralkitDisplayNameController.dispose();
    if (_ownsMainScrollController) {
      _mainScrollController.dispose();
    }
    _proxyTagsScrollController.dispose();
    _customFieldsScrollController.dispose();
    _customFieldLongTextScrollController.dispose();
    _viewAnimationController.dispose();
    _customFieldsEditorController
      ..removeListener(_handleCustomFieldsDirtyChanged)
      ..dispose();
    for (final draft in _proxyTagDrafts) {
      draft.dispose();
    }
    super.dispose();
  }

  Future<void> _pickAvatar() async {
    final bytes = await AvatarImagePicker.pickCroppedAvatarBytes(context);
    if (bytes != null && mounted) {
      setState(() => _avatarImageData = bytes);
    }
  }

  String? _proxyTagsJson() => encodeProxyTags(
    _proxyTagDrafts.map(
      (draft) => ProxyTag(
        prefix: draft.prefixController.text,
        suffix: draft.suffixController.text,
      ),
    ),
    emptyAsJsonList: widget.member?.proxyTagsJson != null,
  );

  void _addProxyTag() {
    setState(() => _proxyTagDrafts.add(_ProxyTagDraft()));
  }

  void _removeProxyTag(_ProxyTagDraft draft) {
    setState(() {
      _proxyTagDrafts.remove(draft);
      draft.dispose();
    });
  }

  void _swapView(_MemberEditView target) {
    if (target == _view) return;
    // Commit any in-flight save-on-blur before the view swap; without this
    // a focused text field's blur listener fires after the widget tree
    // rebuilds and the pending value races the next save.
    FocusScope.of(context).unfocus();
    setState(() {
      _viewFrom = _view;
      _view = target;
    });
    _viewAnimationController.forward(from: 0);
  }

  void _openProxyTags() {
    _proxyTagsOpened = true;
    _swapView(_MemberEditView.proxyTags);
  }

  void _openCustomFields() {
    _customFieldsOpened = true;
    _swapView(_MemberEditView.customFields);
  }

  void _openCustomFieldLongTextEditor(
    CustomField field,
    TextEditingController controller,
    FocusNode focusNode,
  ) {
    _customFieldLongTextField = field;
    _customFieldLongTextController = controller;
    _customFieldLongTextFocusNode = focusNode;
    _showCustomFieldLongTextPreview = false;
    _customFieldLongTextEditSessionId = const Uuid().v4();
    _swapView(_MemberEditView.customFieldLongText);
    _focusDetailEditorAfterTransition(
      _MemberEditView.customFieldLongText,
      focusNode,
    );
  }

  Future<void> _openBioEditor() async {
    if (widget.embedded) {
      _bioEditorOpened = true;
      _swapView(_MemberEditView.bio);
      _focusDetailEditorAfterTransition(_MemberEditView.bio, _bioFocusNode);
      return;
    }

    final result = await showFullScreenMarkdownEditor(
      context: context,
      title: context.l10n.memberBioLabel,
      initialText: _bioController.text,
      hintText: context.l10n.memberBioHint,
      memberId: _memberId,
    );
    if (result != null && mounted) {
      setState(() => _bioController.text = result);
    }
  }

  void _focusDetailEditorAfterTransition(
    _MemberEditView target,
    FocusNode focusNode,
  ) {
    if (!widget.embedded) return;
    late AnimationStatusListener listener;
    listener = (status) {
      if (status != AnimationStatus.completed &&
          status != AnimationStatus.dismissed) {
        return;
      }
      _viewAnimationController.removeStatusListener(listener);
      if (status != AnimationStatus.completed) return;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _view != target || !focusNode.canRequestFocus) return;
        focusNode.requestFocus();
      });
    };
    _viewAnimationController.addStatusListener(listener);
  }

  void _popToMain() => _swapView(_MemberEditView.main);
  void _popFromDetailView() {
    if (_view == _MemberEditView.customFieldLongText) {
      unawaited(_closeCustomFieldLongTextEditor());
      return;
    }
    _popToMain();
  }

  // At rest in a detail view, controller=1.0 (_view centered); rightward
  // drag decrements toward 0.0 (_viewFrom=main centered). On commit we
  // collapse _view/_viewFrom to main so the state machine matches reality.
  void _handleSwipeBackStart(DragStartDetails details) {
    if (_swiping) return;
    if (_view == _MemberEditView.main) return;
    if (_viewAnimationController.status != AnimationStatus.completed &&
        _viewAnimationController.status != AnimationStatus.dismissed) {
      return;
    }
    _swiping = true;
    FocusScope.of(context).unfocus();
  }

  void _handleSwipeBackUpdate(DragUpdateDetails details) {
    if (!_swiping) return;
    final width = MediaQuery.of(context).size.width;
    if (width <= 0) return;
    final delta = (details.primaryDelta ?? 0) / width;
    _viewAnimationController.value = (_viewAnimationController.value - delta)
        .clamp(0.0, 1.0);
  }

  void _handleSwipeBackEnd(DragEndDetails details) {
    if (!_swiping) return;
    _swiping = false;
    final velocity = details.primaryVelocity ?? 0;
    final shouldComplete =
        _viewAnimationController.value < 0.5 || velocity > 700;
    if (shouldComplete) {
      if (_view == _MemberEditView.customFieldLongText) {
        unawaited(_closeCustomFieldLongTextEditor());
        return;
      }
      _viewAnimationController.animateTo(0.0).then((_) {
        if (!mounted) return;
        setState(() {
          _viewFrom = _MemberEditView.main;
          _view = _MemberEditView.main;
        });
      });
    } else {
      _viewAnimationController.animateTo(1.0);
    }
  }

  void _handleSwipeBackCancel() {
    if (!_swiping) return;
    _swiping = false;
    _viewAnimationController.animateTo(1.0);
  }

  Member _previewMember() {
    final name = _nameController.text.trim();
    final emoji = _emojiController.text.trim();
    final displayName = _displayNameController.text.trim();
    final pluralkitDisplayName = _pluralkitDisplayNameController.text.trim();
    final pronouns = _pronounsController.text.trim();
    final ageText = _ageController.text.trim();
    final age = ageText.isNotEmpty ? ageText : null;
    final colorHex = _colorHexController.text.trim();
    final birthdayWire = _birthday == null
        ? null
        : formatBirthdayWire(_birthday!, hideYear: _birthdayHideYear);

    return (widget.member ??
            Member(
              id: _memberId,
              name: name.isNotEmpty ? name : '',
              emoji: emoji,
              createdAt: _createdAt,
            ))
        .copyWith(
          name: name.isNotEmpty ? name : (widget.member?.name ?? ''),
          pronouns: pronouns.isNotEmpty ? pronouns : null,
          emoji: emoji,
          age: age,
          birthday: birthdayWire,
          createdAt: _createdAt,
          proxyTagsJson: _proxyTagsJson(),
          displayName: displayName.isNotEmpty ? displayName : null,
          pluralkitDisplayName: pluralkitDisplayName.isNotEmpty
              ? pluralkitDisplayName
              : null,
          avatarImageData: _avatarImageData,
          customColorEnabled: _customColorEnabled,
          customColorHex: _customColorEnabled && colorHex.isNotEmpty
              ? colorHex
              : null,
          profileHeaderSource: _profileHeaderSource,
          profileHeaderLayout: _profileHeaderLayout,
          profileHeaderVisible: _profileHeaderVisible,
          nameStyleFont: _nameStyleFont,
          nameStyleBold: _nameStyleBold,
          nameStyleItalic: _nameStyleItalic,
          nameStyleColorMode: _nameStyleColorMode,
          nameStyleColorHex: _nameStyleColorMode == MemberNameColorMode.custom
              ? _nameStyleColorHex
              : null,
          profileHeaderImageData: _profileHeaderImageData,
        );
  }

  Color? _previewColor() {
    if (!_customColorEnabled) return null;
    final hex = _colorHexController.text.trim();
    if (hex.isEmpty) return null;
    try {
      return AppColors.fromHex(hex);
    } catch (_) {
      return null;
    }
  }

  String _normalizeColorHexForField(String? hex) {
    final cleaned = (hex ?? '').trim().replaceFirst('#', '');
    if (cleaned.length == 8 && cleaned.toUpperCase().startsWith('FF')) {
      return cleaned.substring(2).toUpperCase();
    }
    return cleaned.toUpperCase();
  }

  bool _hasText(String? value) => value != null && value.trim().isNotEmpty;

  String _colorToFieldHex(Color color) {
    final value = color.toARGB32() & 0xFFFFFF;
    return value.toRadixString(16).padLeft(6, '0').toUpperCase();
  }

  Uint8List? _copyBytes(Uint8List? bytes) =>
      bytes == null ? null : Uint8List.fromList(bytes);

  bool _bytesEqual(Uint8List? left, Uint8List? right) {
    if (left == null || right == null) return left == right;
    return listEquals(left, right);
  }

  Future<void> _openCustomColorPicker() async {
    var pickerColor = _previewColor() ?? const Color(0xFFAF8EE9);

    await PrismDialog.show<void>(
      context: context,
      title: context.l10n.settingsAccentColorPickerTitle,
      builder: (_) {
        return ColorPicker(
          pickerColor: pickerColor,
          onColorChanged: (color) {
            pickerColor = color;
          },
          enableAlpha: false,
          hexInputBar: true,
          labelTypes: const [],
          portraitOnly: true,
          pickerAreaHeightPercent: 0.7,
        );
      },
      actions: [
        PrismButton(
          onPressed: () => Navigator.of(context, rootNavigator: true).pop(),
          label: context.l10n.cancel,
        ),
        PrismButton(
          onPressed: () {
            Navigator.of(context, rootNavigator: true).pop();
            setState(() {
              _colorHexController.text = _colorToFieldHex(pickerColor);
            });
          },
          label: context.l10n.settingsAccentColorSelect,
          tone: PrismButtonTone.filled,
        ),
      ],
    );
  }

  Future<void> _pickBirthday(BuildContext anchorContext) async {
    // When hiding the year we still need an anchor year for the picker; pin
    // to year 2000 so month/day wrap normally. When the user has a real year
    // already, seed from that; otherwise default to 20 years ago as a
    // reasonable scroll starting point.
    final initial = _birthday != null && !isBirthdayYearHidden(_birthday!)
        ? _birthday!
        : _birthday != null
        ? DateTime(2000, _birthday!.month, _birthday!.day)
        : DateTime(DateTime.now().year - 20, 1, 1);
    final picked = await showPrismDatePicker(
      context: context,
      anchorContext: anchorContext,
      initialDate: initial,
      firstDate: DateTime(1),
      lastDate: DateTime(9999, 12, 31),
    );
    if (picked != null && mounted) {
      setState(() => _birthday = picked);
    }
  }

  Future<void> _pickCreatedAt(BuildContext anchorContext) async {
    final picked = await showPrismDatePicker(
      context: context,
      anchorContext: anchorContext,
      initialDate: _createdAt,
      firstDate: DateTime(2000),
      lastDate: DateTime.now(),
    );
    if (picked != null && mounted) {
      setState(() => _createdAt = picked);
    }
  }

  Color? _previewNameStyleColor() {
    if (_nameStyleColorMode != MemberNameColorMode.custom) return null;
    final hex = _nameStyleColorHexController.text.trim();
    if (hex.isEmpty) return null;
    try {
      return AppColors.fromHex(hex);
    } catch (_) {
      return null;
    }
  }

  Future<void> _openNameStyleColorPicker() async {
    var pickerColor = _previewNameStyleColor() ?? const Color(0xFFB498C2);

    await PrismDialog.show<void>(
      context: context,
      title: context.l10n.memberNameStyleColorLabel,
      builder: (_) {
        return ColorPicker(
          pickerColor: pickerColor,
          onColorChanged: (color) {
            pickerColor = color;
          },
          enableAlpha: false,
          hexInputBar: true,
          labelTypes: const [],
          portraitOnly: true,
          pickerAreaHeightPercent: 0.7,
        );
      },
      actions: [
        PrismButton(
          onPressed: () => Navigator.of(context, rootNavigator: true).pop(),
          label: context.l10n.cancel,
        ),
        PrismButton(
          onPressed: () {
            Navigator.of(context, rootNavigator: true).pop();
            final hex = _colorToFieldHex(pickerColor);
            setState(() {
              _nameStyleColorHexController.text = hex;
              _nameStyleColorHex = hex;
            });
          },
          label: context.l10n.settingsAccentColorSelect,
          tone: PrismButtonTone.filled,
        ),
      ],
    );
  }

  BioImageProcessor _getBioProcessor() =>
      ref.read(bioImageProcessorProvider(_bioEditSessionId));

  BioImageProcessor _getCustomFieldLongTextProcessor() =>
      ref.read(bioImageProcessorProvider(_customFieldLongTextEditSessionId));

  Future<bool> _handleBioPasteImage() async {
    final ClipboardImageData? image;
    try {
      image = await ref.read(appClipboardReaderProvider).readImage();
    } catch (_) {
      return false;
    }
    if (image == null || !mounted) return false;
    final button = _bioImageButtonKey.currentState;
    if (button == null) return false;
    await button.insertImageFromBytes(image.bytes);
    return true;
  }

  Future<bool> _handleCustomFieldLongTextPasteImage() async {
    final ClipboardImageData? image;
    try {
      image = await ref.read(appClipboardReaderProvider).readImage();
    } catch (_) {
      return false;
    }
    if (image == null || !mounted) return false;
    final button = _customFieldLongTextImageButtonKey.currentState;
    if (button == null) return false;
    await button.insertImageFromBytes(image.bytes);
    return true;
  }

  Future<bool> _stageAndCommitBioImages() async {
    if (!widget.embedded ||
        (!_bioEditorOpened &&
            !hasStageableMarkdownImageRefs(_bioController.text))) {
      return true;
    }

    final shouldContinue = await promptAndStageRemoteMarkdownImages(
      context: context,
      ref: ref,
      controller: _bioController,
      sessionId: _bioEditSessionId,
    );
    if (!shouldContinue || !mounted) return false;

    var failedTags = const <String>[];
    try {
      failedTags = await _getBioProcessor().commitStaged();
    } catch (_) {
      // Keep save moving; unresolved tags render unavailable.
    }
    if (!mounted) return false;
    if (failedTags.isNotEmpty) {
      PrismToast.error(context, message: context.l10n.mediaSomeImagesNotSaved);
    }
    return true;
  }

  Future<bool> _stageAndCommitCustomFieldLongTextImages() async {
    final controller = _customFieldLongTextController;
    if (controller is! MarkdownEditingController) return true;
    if (hasStageableMarkdownImageRefs(controller.text)) {
      final shouldContinue = await promptAndStageRemoteMarkdownImages(
        context: context,
        ref: ref,
        controller: controller,
        sessionId: _customFieldLongTextEditSessionId,
      );
      if (!shouldContinue || !mounted) return false;
    }

    var failedTags = const <String>[];
    try {
      failedTags = await _getCustomFieldLongTextProcessor().commitStaged();
    } catch (_) {
      // Keep save moving; unresolved tags render unavailable.
    }
    if (!mounted) return false;
    if (failedTags.isNotEmpty) {
      PrismToast.error(context, message: context.l10n.mediaSomeImagesNotSaved);
    }
    return true;
  }

  Future<void> _closeCustomFieldLongTextEditor() async {
    final imagesReady = await _stageAndCommitCustomFieldLongTextImages();
    if (!imagesReady || !mounted) return;
    _swapView(_MemberEditView.customFields);
  }

  Future<bool> _confirmDiscardIfNeeded() async {
    if (_hasUnsavedChanges) {
      final shouldDiscard = await UnsavedChangesGuard.confirmDiscard(context);
      if (!shouldDiscard || !mounted) return false;
      _customFieldsEditorController.discard();
      _discardStagedImages();
    }
    return true;
  }

  Future<void> _requestClose() async {
    final shouldClose = await _confirmDiscardIfNeeded();
    if (!shouldClose || !mounted) return;

    if (widget.embedded) {
      widget.onCancel?.call();
    } else if (mounted) {
      await Navigator.of(context).maybePop();
    }
  }

  Future<_AlwaysFrontingSessionChoice?> _showAlwaysFrontingSessionChoiceDialog(
    Member member, {
    required Set<String> sessionIdsToEnd,
  }) {
    final l10n = context.l10n;
    final frontingTerms = readFrontingTerms(context, ref);
    return PrismDialog.show<_AlwaysFrontingSessionChoice>(
      context: context,
      title: '${frontingTerms.endCurrentAction}?',
      message: l10n.memberAlwaysFrontingEndPromptMessage(member.name),
      builder: (ctx) => Wrap(
        alignment: WrapAlignment.end,
        spacing: 8,
        runSpacing: 8,
        children: [
          PrismButton(
            label: l10n.cancel,
            tone: PrismButtonTone.outlined,
            onPressed: () => Navigator.of(ctx).pop(),
          ),
          PrismButton(
            label: frontingTerms.keepCurrentAction,
            tone: PrismButtonTone.filled,
            onPressed: () => Navigator.of(ctx).pop(
              const _AlwaysFrontingSessionChoice(
                action: _AlwaysFrontingSessionAction.keepFronting,
              ),
            ),
          ),
          PrismButton(
            label: frontingTerms.endCurrentAction,
            tone: PrismButtonTone.destructive,
            onPressed: () => Navigator.of(ctx).pop(
              _AlwaysFrontingSessionChoice(
                action: _AlwaysFrontingSessionAction.endFronting,
                sessionIdsToEnd: sessionIdsToEnd,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<Set<String>> _activeNormalSessionIdsForMember(String memberId) async {
    final active = await ref
        .read(frontingSessionRepositoryProvider)
        .getAllActiveSessionsUnfiltered();
    return {
      for (final session in active)
        if (session.memberId == memberId && !session.isSleep) session.id,
    };
  }

  Future<_AlwaysFrontingSessionChoice?> _maybeAskAlwaysFrontingSessionChoice(
    Member updated,
  ) async {
    final previous = widget.member;
    if (previous == null) {
      return const _AlwaysFrontingSessionChoice(
        action: _AlwaysFrontingSessionAction.endFronting,
      );
    }
    if (!previous.isActive || previous.isDeleted) {
      return const _AlwaysFrontingSessionChoice(
        action: _AlwaysFrontingSessionAction.endFronting,
      );
    }
    if (!previous.isAlwaysFronting || updated.isAlwaysFronting) {
      return const _AlwaysFrontingSessionChoice(
        action: _AlwaysFrontingSessionAction.endFronting,
      );
    }
    if (!updated.isActive || updated.isDeleted) {
      return const _AlwaysFrontingSessionChoice(
        action: _AlwaysFrontingSessionAction.endFronting,
      );
    }
    final sessionIdsToEnd = await _activeNormalSessionIdsForMember(updated.id);
    if (sessionIdsToEnd.isEmpty) {
      return const _AlwaysFrontingSessionChoice(
        action: _AlwaysFrontingSessionAction.endFronting,
        sessionIdsToEnd: <String>{},
      );
    }
    if (!mounted) return null;
    return _showAlwaysFrontingSessionChoiceDialog(
      updated,
      sessionIdsToEnd: sessionIdsToEnd,
    );
  }

  /// Flush staged custom-field edits, collapsing the per-field `upsertValue`
  /// fsyncs into one via [CustomFieldsRepository.commitValueBatch]. `commit()`'s
  /// per-field failure semantics are unchanged (it still catches each field and
  /// returns the failures map).
  Future<Map<String, Object>> _commitCustomFields() {
    // Nothing staged → skip the transaction entirely (prior direct-commit path).
    if (_customFieldsEditorController.dirtyCount == 0) {
      return _customFieldsEditorController.commit();
    }
    return ref
        .read(customFieldsRepositoryProvider)
        .commitValueBatch(_customFieldsEditorController.commit);
  }

  Future<void> _save() async {
    if (_saving) return;
    if (!_formKey.currentState!.validate()) {
      // Staged custom-field edits survive in the controller; surface that
      // so the user doesn't tap Save twice and walk away thinking nothing
      // was saved (or that their custom-field work was lost).
      if (_customFieldsEditorController.hasPendingChanges && mounted) {
        PrismToast.error(
          context,
          message: context.l10n.memberCustomFieldsPendingNote,
        );
      }
      return;
    }

    setState(() => _saving = true);

    // Per-phase save timing for AddMemberPerfLog.
    final perfTotal = Stopwatch()..start();
    final perfDirtyFields = _customFieldsEditorController.dirtyCount;
    var perfCommitMs = 0;
    var perfMemberMs = 0;
    var perfPkMs = 0;
    // Stamped before the PK push dialog; falls back to live elapsed when no
    // dialog shows (e.g. edit).
    int? perfTotalMs;

    final bioImagesReady = await _stageAndCommitBioImages();
    if (!bioImagesReady || !mounted) {
      if (mounted) setState(() => _saving = false);
      return;
    }

    final name = _nameController.text.trim();
    final pronouns = _pronounsController.text.trim();
    final bio = _bioController.text.trim();
    final emoji = _emojiController.text.trim();
    final ageText = _ageController.text.trim();
    final age = ageText.isNotEmpty ? ageText : null;
    final colorHex = _customColorEnabled
        ? _colorHexController.text.trim().isNotEmpty
              ? _colorHexController.text.trim()
              : null
        : null;
    final nameStyleColorHex = _nameStyleColorMode == MemberNameColorMode.custom
        ? _nameStyleColorHexController.text.trim().isNotEmpty
              ? _nameStyleColorHexController.text.trim()
              : null
        : null;
    final displayName = _displayNameController.text.trim();
    final pluralkitDisplayName = _pluralkitDisplayNameController.text.trim();
    // Preserve PK's `YYYY-MM-DD` wire format so round-trips stay byte-identical;
    // `0004-MM-DD` is the "no year" sentinel that PK uses when the year is hidden.
    final birthdayWire = _birthday == null
        ? null
        : formatBirthdayWire(_birthday!, hideYear: _birthdayHideYear);
    final proxyTagsJson = _proxyTagsJson();

    // Import external bio images before saving so peers never see raw URLs.
    // Staged editor images were already committed for dedup.
    var finalBio = bio;
    try {
      final mediaRepo = ref.read(mediaAttachmentRepositoryProvider);
      if (bio.contains('http') && mediaRepo is DriftMediaAttachmentRepository) {
        final importer = BioImageImporter(
          mediaService: ref.read(mediaServiceProvider),
          repository: mediaRepo,
        );
        finalBio = await importer.processBio(bio);
      }
    } catch (_) {
      // Don't block the save flow if URL import fails; the original URL stays
      // in the bio and renders as missing.
    }
    if (!mounted) return;

    Map<String, Object> customFieldFailures = const {};
    try {
      final notifier = ref.read(membersNotifierProvider.notifier);

      if (widget.isEditing) {
        final updated = widget.member!.copyWith(
          name: name,
          pronouns: pronouns.isNotEmpty ? pronouns : null,
          emoji: emoji,
          age: age,
          bio: finalBio.isNotEmpty ? finalBio : null,
          avatarImageData: _avatarImageData,
          isAdmin: _isAdmin,
          markdownEnabled: _markdownEnabled,
          customColorEnabled: _customColorEnabled,
          customColorHex: colorHex,
          displayName: displayName.isNotEmpty ? displayName : null,
          pluralkitDisplayName: pluralkitDisplayName.isNotEmpty
              ? pluralkitDisplayName
              : null,
          birthday: birthdayWire,
          proxyTagsJson: proxyTagsJson,
          isAlwaysFronting: _isAlwaysFronting,
          createdAt: _createdAt,
          profileHeaderSource: _profileHeaderSource,
          profileHeaderLayout: _profileHeaderLayout,
          profileHeaderVisible: _profileHeaderVisible,
          nameStyleFont: _nameStyleFont,
          nameStyleBold: _nameStyleBold,
          nameStyleItalic: _nameStyleItalic,
          nameStyleColorMode: _nameStyleColorMode,
          nameStyleColorHex: nameStyleColorHex,
          profileHeaderImageData: _profileHeaderImageData,
        );
        final alwaysFrontingSessionChoice =
            await _maybeAskAlwaysFrontingSessionChoice(updated);
        if (!mounted || alwaysFrontingSessionChoice == null) return;

        // Best-effort: a partial custom-field failure must NOT block the
        // member row write. Otherwise fields 1..N-1 land + emit but the
        // member's own columns and field N never persist, leaving peers and
        // the local profile out of sync with what the user sees.
        final perfCommitSw = Stopwatch()..start();
        customFieldFailures = await _commitCustomFields();
        perfCommitMs = perfCommitSw.elapsedMilliseconds;
        final perfMemberSw = Stopwatch()..start();
        await notifier.updateMember(
          updated,
          endPreviousAlwaysFrontingSessions:
              alwaysFrontingSessionChoice.shouldEndFronting,
          previousAlwaysFrontingSessionIdsToEnd:
              alwaysFrontingSessionChoice.sessionIdsToEnd,
        );
        perfMemberMs = perfMemberSw.elapsedMilliseconds;
      } else {
        final perfCommitSw = Stopwatch()..start();
        customFieldFailures = await _commitCustomFields();
        perfCommitMs = perfCommitSw.elapsedMilliseconds;
        final perfMemberSw = Stopwatch()..start();
        await notifier.createMember(
          id: _memberId,
          name: name,
          pronouns: pronouns.isNotEmpty ? pronouns : null,
          emoji: emoji,
          age: age,
          bio: finalBio.isNotEmpty ? finalBio : null,
          avatarImageData: _avatarImageData,
          isAdmin: _isAdmin,
          customColorHex: colorHex,
          isAlwaysFronting: _isAlwaysFronting,
          createdAt: _createdAt,
          displayName: displayName.isNotEmpty ? displayName : null,
          pluralkitDisplayName: pluralkitDisplayName.isNotEmpty
              ? pluralkitDisplayName
              : null,
          birthday: birthdayWire,
          proxyTagsJson: proxyTagsJson,
          profileHeaderSource: _profileHeaderSource,
          profileHeaderLayout: _profileHeaderLayout,
          profileHeaderVisible: _profileHeaderVisible,
          nameStyleFont: _nameStyleFont,
          nameStyleBold: _nameStyleBold,
          nameStyleItalic: _nameStyleItalic,
          nameStyleColorMode: _nameStyleColorMode,
          nameStyleColorHex: nameStyleColorHex,
          profileHeaderImageData: _profileHeaderImageData,
        );
        perfMemberMs = perfMemberSw.elapsedMilliseconds;
      }

      _saved = true;

      // Schedule deferred orphan reconciliation for bio images.
      // Runs even when bio is empty — clearing all text should orphan-delete
      // all images. Uses the rewritten bio so freshly-tagged images count as
      // referenced.
      _reconcileBioImageOrphans(_memberId, finalBio);

      // On member creation (NOT edit), if PluralKit is paired-and-ready but
      // general push sync is disabled, prompt the user to one-shot push this
      // new member without changing their global sync settings. The dialog
      // handles its own success/error feedback; we always close the sheet
      // afterwards regardless of dialog outcome (push / keep-local / dismiss).
      if (!widget.isEditing && mounted) {
        // Await the persisted PK settings before reading the gate. Each of
        // these notifiers loads from the DAO asynchronously on first read
        // (fire-and-forget in build()), so a synchronous read on the first
        // member creation after launch could see defaults and either prompt
        // when it shouldn't or skip when it should.
        final perfPkSw = Stopwatch()..start();
        await Future.wait<void>([
          ref.read(pluralKitSyncServiceProvider).loadState(),
          ref.read(pkSyncDirectionProvider.notifier).load(),
          ref.read(pkSyncModeProvider.notifier).load(),
        ]);
        perfPkMs = perfPkSw.elapsedMilliseconds;
        if (!mounted) return;
        final pkSyncState = ref.read(pluralKitSyncProvider);
        final pushEnabled = ref.read(pkSyncDirectionProvider).pushEnabled;
        final mode = ref.read(pkSyncModeProvider);
        final pushDisabled = !pushEnabled || mode == PkSyncMode.liveFrontsOnly;
        perfTotalMs = perfTotal.elapsedMilliseconds;
        if (pkSyncState.canAutoSync && pushDisabled) {
          await showPkPushNewMemberDialog(
            context,
            memberId: _memberId,
            memberName: name,
          );
        }
      }

      AddMemberPerfLog.record(
        AddMemberPerfEntry(
          isEditing: widget.isEditing,
          totalMs: perfTotalMs ?? perfTotal.elapsedMilliseconds,
          customFieldCommitMs: perfCommitMs,
          dirtyCustomFields: perfDirtyFields,
          memberWriteMs: perfMemberMs,
          pkReloadMs: perfPkMs,
          avatarBytes: _avatarImageData?.length ?? 0,
          headerBytes: _profileHeaderImageData?.length ?? 0,
          memberCount: ref.read(activeMemberListProvider).value?.length ?? -1,
        ),
      );

      if (mounted) {
        if (customFieldFailures.isEmpty) {
          Haptics.success();
          if (widget.embedded) {
            widget.onSaved?.call(true);
          } else {
            Navigator.of(context).pop(true);
          }
        } else {
          // Member row + (count - failures.length) custom fields persisted.
          // Show a non-fatal toast naming the failures and keep the sheet
          // open — the failed editors stayed dirty so the user can retry by
          // tapping Save again.
          _showCustomFieldFailureToast(customFieldFailures);
        }
      }
    } catch (e) {
      if (mounted) {
        PrismToast.error(
          context,
          message: context.l10n.memberErrorSaving(
            readTerminology(context, ref).singularLower,
            e,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _reconcileBioImageOrphans(String memberId, String bioText) {
    // Capture repo before the deferred callback — ref may not be valid after
    // the sheet is popped/disposed.
    final repo = ref.read(mediaAttachmentRepositoryProvider);
    Future.delayed(Duration.zero, () async {
      try {
        final attachments = await repo.getForMember(memberId);
        if (attachments.isEmpty) return;

        // Parse prism-media:// URIs referenced in the bio text.
        final referenced = <String>{};
        final pattern = RegExp(r'prism-media://([a-zA-Z0-9-]+)');
        for (final match in pattern.allMatches(bioText)) {
          final mediaId = match.group(1);
          if (mediaId != null) referenced.add(mediaId);
        }

        // Soft-delete any attachment whose media ID is no longer in the bio.
        for (final attachment in attachments) {
          if (!referenced.contains(attachment.mediaId)) {
            await repo.softDeleteBioMedia(attachment.id);
          }
        }
      } catch (_) {
        // Don't let orphan cleanup failure surface to the user.
      }
    });
  }

  void _showCustomFieldFailureToast(Map<String, Object> failures) {
    final l10n = context.l10n;
    if (failures.length == 1) {
      final fieldId = failures.keys.single;
      // Look up the field's display name via the staged-edit controller's
      // own registry — it's the same provider the editors render from, so
      // the name we show matches the row the user just tried to save.
      final name =
          _customFieldsEditorController.displayNameFor(fieldId) ??
          _customFieldNameFromProvider(fieldId);
      PrismToast.error(
        context,
        message: l10n.memberSavePartialFailureSingle(name ?? fieldId),
      );
    } else {
      PrismToast.error(
        context,
        message: l10n.memberSavePartialFailureMultiple(failures.length),
      );
    }
  }

  /// Fallback display-name lookup when the editor's state is no longer
  /// registered (e.g. detail view was dismissed before _save resolved).
  String? _customFieldNameFromProvider(String fieldId) {
    return ref
        .read(topLevelCustomFieldsProvider)
        .maybeWhen(
          data: (fields) {
            for (final f in fields) {
              if (f.id == fieldId) return f.name;
            }
            return null;
          },
          orElse: () => null,
        );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final terms = watchTerminology(context, ref);
    final l10n = context.l10n;
    final mentionCandidates =
        ref.watch(userVisibleMemberListProvider).value ?? const <Member>[];
    final mentionMemberMap = {
      for (final member in mentionCandidates) member.id: member,
    };
    final preferDisplayName = ref.watch(memberNamePreferDisplayProvider);
    _bioController.updateTheme(context);
    _bioController.updateMentionMembers(
      mentionMemberMap,
      preferDisplayName: preferDisplayName,
    );

    final canSave = _nameController.text.trim().isNotEmpty;
    final inDetailView = _view != _MemberEditView.main;

    if (widget.embedded && _bioEditorOpened) {
      try {
        ref.watch(bioImageProcessorProvider(_bioEditSessionId));
      } catch (_) {}
    }
    if (_view == _MemberEditView.customFieldLongText) {
      try {
        ref.watch(bioImageProcessorProvider(_customFieldLongTextEditSessionId));
      } catch (_) {}
    }

    return ListenableBuilder(
      listenable: Listenable.merge([
        _nameController,
        _pronounsController,
        _bioController,
        _emojiController,
        _ageController,
        _colorHexController,
        _nameStyleColorHexController,
        _displayNameController,
        for (final draft in _proxyTagDrafts) ...[
          draft.prefixController,
          draft.suffixController,
        ],
      ]),
      builder: (context, _) {
        // Embedded panes delegate route-level back to their parent.
        return PopScope<Object?>(
          canPop: _view == _MemberEditView.main,
          onPopInvokedWithResult: (didPop, _) {
            if (didPop) return;
            if (_view != _MemberEditView.main) {
              _popFromDetailView();
            }
          },
          child: UnsavedChangesGuard<bool>(
            hasUnsavedChanges: _hasUnsavedChanges,
            isActive: !widget.embedded && _view == _MemberEditView.main,
            onDiscard: () {
              _customFieldsEditorController.discard();
              _discardStagedImages();
            },
            child: SafeArea(
              child: Form(
                key: _formKey,
                // ClipRect silences the assertion during the bottom-sheet
                // dismiss animation, when the parent's height passes briefly
                // through values smaller than topBarHeight + 8.
                child: ClipRect(
                  child: Column(
                    children: [
                      PrismSheetTopBar(
                        title: _topBarTitleFor(_view, terms, context),
                        titleWidget: inDetailView
                            ? null
                            : PrismSegmentedControl<_MemberEditTab>(
                                selected: _tab,
                                onChanged: (t) => setState(() => _tab = t),
                                segments: [
                                  PrismSegment(
                                    value: _MemberEditTab.edit,
                                    label: l10n.memberEditTabEdit,
                                  ),
                                  PrismSegment(
                                    value: _MemberEditTab.style,
                                    label: l10n.memberEditTabStyle,
                                  ),
                                ],
                              ),
                        leading: inDetailView
                            ? PrismGlassIconButton(
                                icon: AppIcons.arrowBack,
                                size: PrismTokens.topBarActionSize,
                                tooltip: l10n.memberEditDetailBackTooltip(
                                  terms.singularLower,
                                ),
                                semanticLabel: l10n.memberEditDetailBackTooltip(
                                  terms.singularLower,
                                ),
                                onPressed: _popFromDetailView,
                              )
                            : widget.embedded
                            ? PrismGlassIconButton(
                                icon: AppIcons.close,
                                size: PrismTokens.topBarActionSize,
                                tooltip: l10n.close,
                                semanticLabel: l10n.close,
                                onPressed: _requestClose,
                              )
                            : null,
                        // In a detail view the check pops back to main rather
                        // than saving the whole form. Saving lives on main where
                        // the user can see what they're about to commit.
                        trailing: inDetailView
                            ? _buildDetailTopBarTrailing()
                            : PrismGlassIconButton(
                                icon: AppIcons.check,
                                size: PrismTokens.topBarActionSize,
                                tooltip: l10n.memberSaveTooltip(
                                  terms.singularLower,
                                ),
                                isLoading: _saving,
                                tint: canSave
                                    ? theme.colorScheme.primary
                                    : null,
                                accentIcon: canSave,
                                onPressed: canSave ? _save : null,
                              ),
                      ),
                      const SizedBox(height: 8),
                      Expanded(
                        // PrismSheet.showFullScreen gives a fixed-height
                        // viewport, so the stack doesn't need AnimatedSize.
                        child: Stack(
                          children: [
                            Positioned.fill(
                              child: _MemberEditAnimatedStage(
                                animation: _viewAnimation,
                                activeView: _view,
                                sourceView: _viewFrom,
                                main: _buildMainView(),
                                bio: _bioEditorOpened
                                    ? _buildBioDetailView()
                                    : const SizedBox.shrink(),
                                proxyTags: _proxyTagsOpened
                                    ? _buildProxyTagsDetailView()
                                    : const SizedBox.shrink(),
                                customFields: _customFieldsOpened
                                    ? _buildCustomFieldsDetailView()
                                    : const SizedBox.shrink(),
                                customFieldLongText:
                                    _buildCustomFieldLongTextDetailView(),
                              ),
                            ),
                            // Outside the AnimatedBuilder so the gesture
                            // arena isn't disrupted every animation frame.
                            if (Theme.of(context).platform ==
                                TargetPlatform.iOS)
                              Positioned(
                                left: 0,
                                top: 0,
                                bottom: 0,
                                width: 20,
                                child: GestureDetector(
                                  behavior: HitTestBehavior.translucent,
                                  excludeFromSemantics: true,
                                  onHorizontalDragStart: _handleSwipeBackStart,
                                  onHorizontalDragUpdate:
                                      _handleSwipeBackUpdate,
                                  onHorizontalDragEnd: _handleSwipeBackEnd,
                                  onHorizontalDragCancel:
                                      _handleSwipeBackCancel,
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  String _topBarTitleFor(
    _MemberEditView view,
    Terminology terms,
    BuildContext context,
  ) {
    final l10n = context.l10n;
    switch (view) {
      case _MemberEditView.main:
        return widget.isEditing
            ? l10n.terminologyEditItem(terms.singular)
            : l10n.terminologyNewItem(terms.singular);
      case _MemberEditView.bio:
        return l10n.memberBioLabel;
      case _MemberEditView.proxyTags:
        return l10n.memberSectionProxyTags;
      case _MemberEditView.customFields:
        return l10n.memberSectionCustomFields;
      case _MemberEditView.customFieldLongText:
        return _customFieldLongTextField?.name ??
            l10n.memberSectionCustomFields;
    }
  }

  Widget _buildDetailTopBarTrailing() {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    final doneButton = PrismGlassIconButton(
      icon: AppIcons.check,
      size: PrismTokens.topBarActionSize,
      tooltip: l10n.done,
      tint: theme.colorScheme.primary,
      accentIcon: true,
      onPressed: _view == _MemberEditView.customFieldLongText
          ? () => unawaited(_closeCustomFieldLongTextEditor())
          : _popToMain,
    );

    if (_view != _MemberEditView.bio &&
        _view != _MemberEditView.customFieldLongText) {
      return doneButton;
    }

    final showingPreview = _view == _MemberEditView.customFieldLongText
        ? _showCustomFieldLongTextPreview
        : _showBioPreview;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        PrismGlassIconButton(
          icon: showingPreview ? AppIcons.edit : AppIcons.preview,
          onPressed: _toggleDetailPreview,
          tooltip: showingPreview
              ? l10n.memberBioEditorTooltip
              : l10n.memberBioPreviewTooltip,
          size: PrismTokens.topBarActionSize,
        ),
        const SizedBox(width: 4),
        doneButton,
      ],
    );
  }

  void _toggleDetailPreview() {
    if (_view == _MemberEditView.customFieldLongText) {
      _customFieldLongTextFocusNode?.unfocus();
      setState(() {
        _showCustomFieldLongTextPreview = !_showCustomFieldLongTextPreview;
      });
      return;
    }

    _bioFocusNode.unfocus();
    setState(() {
      _showBioPreview = !_showBioPreview;
    });
  }

  Widget _buildMainView() {
    return ListView(
      controller: _mainScrollController,
      key: const PageStorageKey<String>('member-edit-main'),
      padding: EdgeInsets.only(
        left: 16,
        right: 16,
        bottom: MediaQuery.of(context).viewInsets.bottom + 16,
      ),
      children: _buildMainViewChildren(),
    );
  }

  List<Widget> _buildMainViewChildren() {
    final theme = Theme.of(context);
    final terms = watchTerminology(context, ref);
    final frontingTerms = watchFrontingTerms(context, ref);
    final l10n = context.l10n;

    return [
      if (_tab == _MemberEditTab.style) ...[
        const SizedBox(height: 16),
        MemberProfileHeaderEditor(
          member: _previewMember(),
          source: _profileHeaderSource,
          layout: _profileHeaderLayout,
          visible: _profileHeaderVisible,
          prismHeaderImageData: _profileHeaderImageData,
          pluralKitHeaderImageData: widget.member?.pkBannerImageData,
          onSourceChanged: (source) =>
              setState(() => _profileHeaderSource = source),
          onLayoutChanged: (layout) =>
              setState(() => _profileHeaderLayout = layout),
          onVisibleChanged: (visible) =>
              setState(() => _profileHeaderVisible = visible),
          onPrismHeaderImageChanged: (bytes) =>
              setState(() => _profileHeaderImageData = bytes),
          onAvatarTap: _pickAvatar,
          onAvatarRemove: _avatarImageData != null
              ? () => setState(() => _avatarImageData = null)
              : null,
          showSectionWrapper: false,
        ),
        const SizedBox(height: 32),
        Text(
          l10n.memberNameStyleDialogTitle,
          style: theme.textTheme.labelLarge?.copyWith(
            color: theme.colorScheme.onSurface.withValues(alpha: 0.5),
            fontFamily: theme.textTheme.headlineLarge?.fontFamily,
            fontWeight: FontWeight.w700,
            letterSpacing: theme.textTheme.headlineLarge?.letterSpacing ?? 0,
          ),
        ),
        const SizedBox(height: 12),
        Text(
          l10n.memberNameStyleFontLabel,
          style: theme.textTheme.labelLarge?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 8),
        PrismSegmentedControl<MemberNameFont>(
          selected: _nameStyleFont,
          onChanged: (font) => setState(() => _nameStyleFont = font),
          segments: [
            PrismSegment(
              value: MemberNameFont.standard,
              label: l10n.memberNameStyleFontDefault,
            ),
            PrismSegment(
              value: MemberNameFont.display,
              label: l10n.memberNameStyleFontDisplay,
            ),
            PrismSegment(
              value: MemberNameFont.serif,
              label: l10n.memberNameStyleFontSerif,
            ),
            PrismSegment(
              value: MemberNameFont.mono,
              label: l10n.memberNameStyleFontMono,
            ),
            PrismSegment(
              value: MemberNameFont.rounded,
              label: l10n.memberNameStyleFontRounded,
            ),
          ],
        ),
        const SizedBox(height: 16),
        Text(
          l10n.memberNameStyleStyleLabel,
          style: theme.textTheme.labelLarge?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            PrismButton(
              label: l10n.memberNameStyleBold,
              icon: AppIcons.textBold,
              tone: _nameStyleBold
                  ? PrismButtonTone.filled
                  : PrismButtonTone.subtle,
              density: PrismControlDensity.compact,
              onPressed: () => setState(() => _nameStyleBold = !_nameStyleBold),
            ),
            PrismButton(
              label: l10n.memberNameStyleItalic,
              icon: AppIcons.textItalic,
              tone: _nameStyleItalic
                  ? PrismButtonTone.filled
                  : PrismButtonTone.subtle,
              density: PrismControlDensity.compact,
              onPressed: () =>
                  setState(() => _nameStyleItalic = !_nameStyleItalic),
            ),
          ],
        ),
        const SizedBox(height: 16),
        Text(
          l10n.memberNameStyleColorLabel,
          style: theme.textTheme.labelLarge?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 8),
        PrismSegmentedControl<MemberNameColorMode>(
          selected: _nameStyleColorMode,
          onChanged: (mode) => setState(() {
            _nameStyleColorMode = mode;
            if (mode == MemberNameColorMode.custom &&
                _nameStyleColorHex == null) {
              final seeded = _colorToFieldHex(
                Theme.of(context).colorScheme.primary,
              );
              _nameStyleColorHex = seeded;
              _nameStyleColorHexController.text = seeded;
            }
          }),
          segments: [
            PrismSegment(
              value: MemberNameColorMode.standard,
              label: l10n.memberNameStyleColorDefault,
            ),
            PrismSegment(
              value: MemberNameColorMode.accent,
              label: l10n.memberNameStyleColorAccent,
            ),
            PrismSegment(
              value: MemberNameColorMode.custom,
              label: l10n.memberNameStyleColorCustom,
            ),
          ],
        ),
        if (_nameStyleColorMode == MemberNameColorMode.custom) ...[
          const SizedBox(height: 12),
          Text(
            l10n.memberColorHexLabel,
            style: theme.textTheme.titleSmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 6),
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: PrismTextField(
                    controller: _nameStyleColorHexController,
                    hintText: '#B498C2',
                    prefixText: '#',
                    onChanged: (v) => setState(
                      () => _nameStyleColorHex = v.trim().isNotEmpty
                          ? v.trim()
                          : null,
                    ),
                    suffix: PrismFieldIconButton(
                      icon: AppIcons.colorize,
                      tooltip: l10n.memberNameStyleColorLabel,
                      onPressed: _openNameStyleColorPicker,
                    ),
                    inputFormatters: [
                      FilteringTextInputFormatter.allow(RegExp(r'[0-9a-fA-F]')),
                      LengthLimitingTextInputFormatter(6),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                AspectRatio(
                  aspectRatio: 1,
                  child: Tooltip(
                    message: l10n.memberNameStyleColorLabel,
                    child: Semantics(
                      button: true,
                      label: l10n.memberNameStyleColorLabel,
                      child: GestureDetector(
                        onTap: _openNameStyleColorPicker,
                        child: Container(
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color:
                                _previewNameStyleColor() ??
                                theme.colorScheme.surfaceContainerHighest,
                            border: Border.all(
                              color: theme.colorScheme.outline,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 32),
        Text(
          l10n.memberAccentColorSectionTitle,
          style: theme.textTheme.labelLarge?.copyWith(
            color: theme.colorScheme.onSurface.withValues(alpha: 0.5),
            fontFamily: theme.textTheme.headlineLarge?.fontFamily,
            fontWeight: FontWeight.w700,
            letterSpacing: theme.textTheme.headlineLarge?.letterSpacing ?? 0,
          ),
        ),
        const SizedBox(height: 12),
        PrismSwitchRow(
          title: l10n.memberCustomColorTitle,
          subtitle: l10n.memberCustomColorSubtitle(terms.singularLower),
          value: _customColorEnabled,
          onChanged: (v) => setState(() => _customColorEnabled = v),
        ),
        if (_customColorEnabled) ...[
          const SizedBox(height: 8),
          Text(
            l10n.memberColorHexLabel,
            style: theme.textTheme.titleSmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 6),
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: PrismTextField(
                    controller: _colorHexController,
                    hintText: '#AF8EE9',
                    prefixText: '#',
                    onChanged: (_) => setState(() {}),
                    suffix: PrismFieldIconButton(
                      icon: AppIcons.colorize,
                      tooltip: l10n.settingsAccentColorPickerTitle,
                      onPressed: _openCustomColorPicker,
                    ),
                    inputFormatters: [
                      FilteringTextInputFormatter.allow(RegExp(r'[0-9a-fA-F]')),
                      LengthLimitingTextInputFormatter(6),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                AspectRatio(
                  aspectRatio: 1,
                  child: Tooltip(
                    message: l10n.settingsAccentColorPickerTitle,
                    child: Semantics(
                      button: true,
                      label: l10n.settingsAccentColorPickerTitle,
                      child: GestureDetector(
                        onTap: _openCustomColorPicker,
                        child: Container(
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color:
                                _previewColor() ??
                                theme.colorScheme.surfaceContainerHighest,
                            border: Border.all(
                              color: theme.colorScheme.outline,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 32),
      ],
      if (_tab == _MemberEditTab.edit) ...[
        PrismPickerTextFieldRow(
          pickerLabel: context.l10n.onboardingAddMemberFieldEmoji,
          picker: PrismEmojiPicker(
            emoji: _emojiController.text.isNotEmpty
                ? _emojiController.text
                : null,
            onSelected: (emoji) {
              setState(() {
                _emojiController.text = emoji;
              });
            },
            onCleared: () {
              setState(_emojiController.clear);
            },
            size: 48,
          ),
          field: PrismTextField(
            controller: _nameController,
            labelText: l10n.memberNameLabel,
            hintText: l10n.memberNameHint,
            textCapitalization: TextCapitalization.words,
            onChanged: (_) => setState(() {}),
            validator: (value) {
              if (value == null || value.trim().isEmpty) {
                return l10n.memberNameRequired;
              }
              return null;
            },
          ),
        ),
        const SizedBox(height: 16),

        PrismTextField(
          controller: _displayNameController,
          labelText: l10n.memberDisplayNameLabel,
          hintText: l10n.memberDisplayNameHint,
          textCapitalization: TextCapitalization.words,
          onChanged: (_) => setState(() {}),
        ),
        if (_showPluralKitDisplayNameField) ...[
          const SizedBox(height: 16),
          PrismTextField(
            controller: _pluralkitDisplayNameController,
            labelText: l10n.memberPluralKitDisplayNameLabel,
            hintText: l10n.memberPluralKitDisplayNameHint,
            textCapitalization: TextCapitalization.words,
            onChanged: (_) => setState(() {}),
          ),
        ],
        const SizedBox(height: 24),
        Text(
          l10n.memberEditSectionAbout,
          style: theme.textTheme.labelLarge?.copyWith(
            color: theme.colorScheme.onSurface.withValues(alpha: 0.5),
            fontFamily: theme.textTheme.headlineLarge?.fontFamily,
            fontWeight: FontWeight.w700,
            letterSpacing: theme.textTheme.headlineLarge?.letterSpacing ?? 0,
          ),
        ),
        const SizedBox(height: 12),

        PrismTextField(
          controller: _pronounsController,
          labelText: l10n.memberPronounsLabel,
          hintText: l10n.memberPronounsHint,
          minLines: 2,
          maxLines: 4,
          keyboardType: TextInputType.multiline,
          textInputAction: TextInputAction.newline,
        ),
        const SizedBox(height: 16),

        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: PrismTextField(
                controller: _ageController,
                labelText: l10n.memberAgeLabel,
                hintText: l10n.memberAgeHint,
                autocorrect: false,
                maxLength: 50,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              flex: 2,
              child: _BirthdayField(
                date: _birthday,
                hideYear: _birthdayHideYear,
                onPick: _pickBirthday,
                onClear: () => setState(() => _birthday = null),
                onToggleHideYear: (v) => setState(() => _birthdayHideYear = v),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        _CreatedAtField(date: _createdAt, onPick: _pickCreatedAt),
        const SizedBox(height: 16),

        Row(
          children: [
            Expanded(
              child: Text(
                l10n.memberBioLabel,
                style: theme.textTheme.titleSmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
            PrismIconButton(
              icon: AppIcons.edit,
              tooltip: l10n.memberBioEditorTooltip,
              onPressed: _openBioEditor,
            ),
          ],
        ),
        const SizedBox(height: 4),
        PrismTextField(
          controller: _bioController,
          hintText: l10n.memberBioHint,
          maxLines: 6,
          minLines: 3,
          textCapitalization: TextCapitalization.sentences,
        ),

        const SizedBox(height: 24),
        _buildCustomFieldsSummaryRow(),
        const SizedBox(height: 8),
        _buildProxyTagsSummaryRow(),

        const SizedBox(height: 24),
        Text(
          l10n.memberEditSectionSettings,
          style: theme.textTheme.labelLarge?.copyWith(
            color: theme.colorScheme.onSurface.withValues(alpha: 0.5),
            fontFamily: theme.textTheme.headlineLarge?.fontFamily,
            fontWeight: FontWeight.w700,
            letterSpacing: theme.textTheme.headlineLarge?.letterSpacing ?? 0,
          ),
        ),
        const SizedBox(height: 12),

        PrismSwitchRow(
          title: l10n.memberMarkdownTitle,
          subtitle: l10n.memberMarkdownSubtitle,
          value: _markdownEnabled,
          onChanged: (v) => setState(() => _markdownEnabled = v),
        ),
        const SizedBox(height: 8),

        PrismSwitchRow(
          title: l10n.memberAdminTitle,
          subtitle: l10n.memberAdminSubtitle,
          value: _isAdmin,
          onChanged: (v) => setState(() => _isAdmin = v),
        ),
        const SizedBox(height: 8),

        PrismSwitchRow(
          title: frontingTerms.alwaysActiveLabel,
          subtitle: l10n.memberAlwaysFrontingSubtitle(terms.singularLower),
          value: _isAlwaysFronting,
          onChanged: (v) => setState(() => _isAlwaysFronting = v),
        ),
        if (_showPluralKitSection && widget.isEditing) ...[
          const SizedBox(height: 16),
          _MemberEditorPluralKitSection(member: widget.member!),
        ],
        const SizedBox(height: 32),
      ],
    ];
  }

  Widget _buildProxyTagsSummaryRow() {
    final l10n = context.l10n;
    final filledCount = _proxyTagDrafts.where((draft) {
      return draft.prefixController.text.isNotEmpty ||
          draft.suffixController.text.isNotEmpty;
    }).length;
    return PrismSettingsRow(
      icon: AppIcons.tag,
      title: l10n.memberSectionProxyTags,
      subtitle: l10n.memberProxyTagsCount(filledCount),
      onTap: _openProxyTags,
    );
  }

  Widget _buildCustomFieldsSummaryRow() {
    final l10n = context.l10n;
    // Loading and error both fall through to "None set" in the subtitle.
    final fieldsAsync = ref.watch(topLevelCustomFieldsProvider);
    final count = fieldsAsync.maybeWhen(
      data: (fields) => fields.where((f) => f.parentFieldId == null).length,
      orElse: () => 0,
    );
    return PrismSettingsRow(
      icon: AppIcons.tuneOutlined,
      title: l10n.memberSectionCustomFields,
      subtitle: l10n.memberCustomFieldsCount(count),
      onTap: _openCustomFields,
    );
  }

  Widget _buildBioDetailView() {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    final processingState = ref.watch(bioImageProcessingStateProvider);
    final isProcessing =
        processingState.status == BioImageProcessingStatus.processing;

    return Stack(
      children: [
        Column(
          children: [
            if (isProcessing) const LinearProgressIndicator(),
            Expanded(
              child: _showBioPreview
                  ? ListView(
                      controller: _bioScrollController,
                      key: const PageStorageKey<String>(
                        'member-edit-bio-preview',
                      ),
                      padding: const EdgeInsets.symmetric(
                        horizontal: PrismTokens.pageHorizontalPadding + 8,
                        vertical: 16,
                      ),
                      children: [
                        if (_bioController.text.trim().isEmpty)
                          Text(
                            l10n.memberBioHint,
                            style: theme.textTheme.bodyLarge?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant
                                  .withValues(alpha: 0.4),
                            ),
                          )
                        else
                          PrismMarkdownText(
                            data: _bioController.text,
                            enabled: true,
                            baseStyle: theme.textTheme.bodyLarge,
                            memberId: _memberId,
                            memberName: _nameController.text.trim(),
                            editSessionId: _bioEditSessionId,
                            mentionsInteractive: false,
                          ),
                      ],
                    )
                  : GestureDetector(
                      onTap: () => _bioFocusNode.requestFocus(),
                      behavior: HitTestBehavior.translucent,
                      child: ListView(
                        controller: _bioScrollController,
                        key: const PageStorageKey<String>('member-edit-bio'),
                        padding: const EdgeInsets.symmetric(
                          horizontal: PrismTokens.pageHorizontalPadding + 8,
                          vertical: 16,
                        ),
                        children: [
                          ImagePasteRegion(
                            onPasteImage: _handleBioPasteImage,
                            builder: (context, contextMenuBuilder) =>
                                MemberMentionTextField(
                                  controller: _bioController,
                                  focusNode: _bioFocusNode,
                                  hintText: l10n.memberBioHint,
                                  fieldStyle: PrismTextFieldStyle.borderless,
                                  style: theme.textTheme.bodyLarge,
                                  hintStyle: theme.textTheme.bodyLarge
                                      ?.copyWith(
                                        color: theme
                                            .colorScheme
                                            .onSurfaceVariant
                                            .withValues(alpha: 0.4),
                                      ),
                                  minLines: 12,
                                  maxLines: null,
                                  textCapitalization:
                                      TextCapitalization.sentences,
                                  autofocus: !widget.embedded,
                                  contextMenuBuilder: contextMenuBuilder,
                                ),
                          ),
                        ],
                      ),
                    ),
            ),
          ],
        ),
        Positioned(
          right: 16,
          bottom: MediaQuery.of(context).viewInsets.bottom + 16,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              MarkdownTableButton(controller: _bioController),
              const SizedBox(width: 4),
              MarkdownImageButton(
                key: _bioImageButtonKey,
                controller: _bioController,
                sessionId: _bioEditSessionId,
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildProxyTagsDetailView() {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    return ListView(
      controller: _proxyTagsScrollController,
      key: const PageStorageKey<String>('member-edit-proxy-tags'),
      padding: EdgeInsets.only(
        left: 16,
        right: 16,
        top: 8,
        bottom: MediaQuery.of(context).viewInsets.bottom + 16,
      ),
      children: [
        Text(
          l10n.memberProxyTagsLocalDescription,
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 16),
        Align(
          alignment: Alignment.centerLeft,
          child: PrismButton(
            label: l10n.memberProxyTagsAdd,
            icon: AppIcons.add,
            tone: PrismButtonTone.subtle,
            density: PrismControlDensity.compact,
            onPressed: _addProxyTag,
          ),
        ),
        const SizedBox(height: 12),
        if (_proxyTagDrafts.isEmpty)
          Text(
            l10n.memberProxyTagsEmpty,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          )
        else
          for (final draft in _proxyTagDrafts) ...[
            _ProxyTagDraftRow(
              draft: draft,
              onRemove: () => _removeProxyTag(draft),
              onChanged: () => setState(() {}),
            ),
            if (draft != _proxyTagDrafts.last) const SizedBox(height: 12),
          ],
      ],
    );
  }

  Widget _buildCustomFieldsDetailView() {
    return CustomFieldsEditor(
      memberId: _memberId,
      controller: _customFieldsEditorController,
      scrollController: _customFieldsScrollController,
      scrollViewKey: const PageStorageKey<String>('member-edit-custom-fields'),
      padding: EdgeInsets.only(
        left: 16,
        right: 16,
        top: 8,
        bottom: MediaQuery.of(context).viewInsets.bottom + 16,
      ),
      openLongTextEditor: _openCustomFieldLongTextEditor,
    );
  }

  Widget _buildCustomFieldLongTextDetailView() {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    final field = _customFieldLongTextField;
    final controller = _customFieldLongTextController;
    final focusNode = _customFieldLongTextFocusNode;
    if (field == null || controller == null || focusNode == null) {
      return const SizedBox.shrink();
    }
    if (controller is MarkdownEditingController) {
      controller.updateTheme(context);
    }
    final processingState = ref.watch(bioImageProcessingStateProvider);
    final isProcessing =
        processingState.status == BioImageProcessingStatus.processing;
    final hint = l10n.memberCustomFieldEnterHint(field.name.toLowerCase());

    return Stack(
      children: [
        Column(
          children: [
            if (isProcessing) const LinearProgressIndicator(),
            Expanded(
              child: _showCustomFieldLongTextPreview
                  ? ListView(
                      controller: _customFieldLongTextScrollController,
                      key: const PageStorageKey<String>(
                        'member-edit-custom-field-long-text-preview',
                      ),
                      padding: const EdgeInsets.symmetric(
                        horizontal: PrismTokens.pageHorizontalPadding + 8,
                        vertical: 16,
                      ),
                      children: [
                        if (controller.text.trim().isEmpty)
                          Text(
                            hint,
                            style: theme.textTheme.bodyLarge?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant
                                  .withValues(alpha: 0.4),
                            ),
                          )
                        else
                          PrismMarkdownText(
                            data: controller.text,
                            enabled: true,
                            baseStyle: theme.textTheme.bodyLarge,
                            memberId: _memberId,
                            memberName: _nameController.text.trim(),
                            editSessionId: _customFieldLongTextEditSessionId,
                            mentionsInteractive: false,
                          ),
                      ],
                    )
                  : GestureDetector(
                      onTap: focusNode.requestFocus,
                      behavior: HitTestBehavior.translucent,
                      child: ListView(
                        controller: _customFieldLongTextScrollController,
                        key: const PageStorageKey<String>(
                          'member-edit-custom-field-long-text',
                        ),
                        padding: const EdgeInsets.symmetric(
                          horizontal: PrismTokens.pageHorizontalPadding + 8,
                          vertical: 16,
                        ),
                        children: [
                          ImagePasteRegion(
                            onPasteImage: _handleCustomFieldLongTextPasteImage,
                            builder: (context, contextMenuBuilder) =>
                                MemberMentionTextField(
                                  controller: controller,
                                  focusNode: focusNode,
                                  hintText: hint,
                                  fieldStyle: PrismTextFieldStyle.borderless,
                                  style: theme.textTheme.bodyLarge,
                                  hintStyle: theme.textTheme.bodyLarge
                                      ?.copyWith(
                                        color: theme
                                            .colorScheme
                                            .onSurfaceVariant
                                            .withValues(alpha: 0.4),
                                      ),
                                  minLines: 12,
                                  maxLines: null,
                                  textCapitalization:
                                      TextCapitalization.sentences,
                                  autofocus: !widget.embedded,
                                  contextMenuBuilder: contextMenuBuilder,
                                ),
                          ),
                        ],
                      ),
                    ),
            ),
          ],
        ),
        Positioned(
          right: 16,
          bottom: MediaQuery.of(context).viewInsets.bottom + 16,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              MarkdownTableButton(controller: controller),
              const SizedBox(width: 4),
              MarkdownImageButton(
                key: _customFieldLongTextImageButtonKey,
                controller: controller,
                sessionId: _customFieldLongTextEditSessionId,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _MemberEditAnimatedStage extends StatelessWidget {
  const _MemberEditAnimatedStage({
    required this.animation,
    required this.activeView,
    required this.sourceView,
    required this.main,
    required this.bio,
    required this.proxyTags,
    required this.customFields,
    required this.customFieldLongText,
  });

  final Animation<double> animation;
  final _MemberEditView activeView;
  final _MemberEditView sourceView;
  final Widget main;
  final Widget bio;
  final Widget proxyTags;
  final Widget customFields;
  final Widget customFieldLongText;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: animation,
      builder: (context, _) {
        return ClipRect(
          child: Stack(
            clipBehavior: Clip.hardEdge,
            children: [
              _positioned(_MemberEditView.main, main),
              _positioned(_MemberEditView.bio, bio),
              _positioned(_MemberEditView.proxyTags, proxyTags),
              _positioned(_MemberEditView.customFields, customFields),
              _positioned(
                _MemberEditView.customFieldLongText,
                customFieldLongText,
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _positioned(_MemberEditView view, Widget child) {
    return Positioned.fill(
      child: FractionalTranslation(
        translation: _offsetFor(view),
        child: _InactiveWhenHidden(visible: view == activeView, child: child),
      ),
    );
  }

  // Detail views rest right; main rests left.
  Offset _offsetFor(_MemberEditView view) {
    final t = animation.value;
    final from = _restPosition(view, sourceView);
    final to = _restPosition(view, activeView);
    return Offset(from + (to - from) * t, 0);
  }

  double _restPosition(_MemberEditView view, _MemberEditView active) {
    if (view == active) return 0.0;
    return view == _MemberEditView.main ? -1.0 : 1.0;
  }
}

class _ProxyTagDraft {
  _ProxyTagDraft({String? prefix, String? suffix})
    : prefixController = TextEditingController(text: prefix ?? ''),
      suffixController = TextEditingController(text: suffix ?? '');

  factory _ProxyTagDraft.fromTag(ProxyTag tag) =>
      _ProxyTagDraft(prefix: tag.prefix, suffix: tag.suffix);

  final TextEditingController prefixController;
  final TextEditingController suffixController;

  void dispose() {
    prefixController.dispose();
    suffixController.dispose();
  }
}

/// Off-screen-but-mounted views are isolated from pointer, focus, and
/// screen-reader traversal so they don't interfere with the active view.
///
/// The wrapper chain stays constant; only the boolean inputs flip. A
/// shape-toggling implementation (e.g. `visible ? child : IgnorePointer(...)`)
/// would change every descendant's parent chain on navigation, dropping the
/// element/state tree — including any in-flight staged custom-field edits.
class _InactiveWhenHidden extends StatelessWidget {
  const _InactiveWhenHidden({required this.visible, required this.child});

  final bool visible;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final inactive = !visible;
    return IgnorePointer(
      ignoring: inactive,
      child: ExcludeFocus(
        excluding: inactive,
        child: ExcludeSemantics(excluding: inactive, child: child),
      ),
    );
  }
}

class _ProxyTagDraftRow extends StatelessWidget {
  const _ProxyTagDraftRow({
    required this.draft,
    required this.onRemove,
    required this.onChanged,
  });

  final _ProxyTagDraft draft;
  final VoidCallback onRemove;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);

    final removeButton = PrismFieldIconButton(
      icon: AppIcons.deleteOutline,
      tooltip: l10n.memberProxyTagsRemove,
      semanticLabel: l10n.memberProxyTagsRemove,
      color: theme.colorScheme.error,
      onPressed: onRemove,
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < 430;
        final prefixField = PrismTextField(
          controller: draft.prefixController,
          labelText: l10n.memberProxyTagPrefixLabel,
          hintText: l10n.memberProxyTagPrefixHint,
          onChanged: (_) => onChanged(),
          textInputAction: TextInputAction.next,
        );
        final suffixField = PrismTextField(
          controller: draft.suffixController,
          labelText: l10n.memberProxyTagSuffixLabel,
          hintText: l10n.memberProxyTagSuffixHint,
          onChanged: (_) => onChanged(),
        );

        if (compact) {
          return Column(
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: prefixField),
                  const SizedBox(width: 8),
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: removeButton,
                  ),
                ],
              ),
              const SizedBox(height: 8),
              suffixField,
            ],
          );
        }

        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: prefixField),
            const SizedBox(width: 12),
            Expanded(child: suffixField),
            const SizedBox(width: 8),
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: removeButton,
            ),
          ],
        );
      },
    );
  }
}

/// Read-only-looking row that reveals the cupertino date picker when tapped.
/// Shows the formatted birthday or a hint, a "hide year" toggle once a date
/// is set, and a clear button.
class _BirthdayField extends StatelessWidget {
  const _BirthdayField({
    required this.date,
    required this.hideYear,
    required this.onPick,
    required this.onClear,
    required this.onToggleHideYear,
  });

  final DateTime? date;
  final bool hideYear;
  final Future<void> Function(BuildContext anchorContext) onPick;
  final VoidCallback onClear;
  final ValueChanged<bool> onToggleHideYear;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    final locale = Localizations.localeOf(context).toString();

    final effective = date;
    final displayText = effective == null
        ? l10n.memberBirthdayHint
        : (hideYear
              ? formatBirthdayDisplay(
                  DateTime(
                    birthdayNoYearSentinel,
                    effective.month,
                    effective.day,
                  ),
                  locale,
                )
              : formatBirthdayDisplay(effective, locale));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 4, bottom: 6),
          child: Text(
            l10n.memberBirthdayLabel,
            style: theme.textTheme.labelMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        Builder(
          builder: (anchorContext) => InkWell(
            onTap: () => onPick(anchorContext),
            borderRadius: BorderRadius.circular(12),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              decoration: BoxDecoration(
                color: theme.colorScheme.surfaceContainerHighest.withValues(
                  alpha: 0.5,
                ),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                children: [
                  Icon(
                    AppIcons.calendarTodayOutlined,
                    size: 18,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      displayText,
                      style: theme.textTheme.bodyLarge?.copyWith(
                        color: effective == null
                            ? theme.colorScheme.onSurfaceVariant
                            : theme.colorScheme.onSurface,
                      ),
                    ),
                  ),
                  if (effective != null)
                    IconButton(
                      tooltip: l10n.memberBirthdayClear,
                      icon: Icon(
                        AppIcons.close,
                        size: 18,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                      onPressed: onClear,
                    ),
                ],
              ),
            ),
          ),
        ),
        if (effective != null) ...[
          const SizedBox(height: 8),
          PrismSwitchRow(
            title: l10n.memberBirthdayHideYear,
            subtitle: l10n.memberBirthdayHideYearSubtitle,
            value: hideYear,
            onChanged: onToggleHideYear,
          ),
        ],
      ],
    );
  }
}

class _MemberEditorPluralKitSection extends ConsumerWidget {
  const _MemberEditorPluralKitSection({required this.member});

  final Member member;

  Future<void> _exclude(BuildContext context, WidgetRef ref) async {
    await ref.read(memberRepositoryProvider).excludePluralKitSync(member.id);
    // Refresh the management controller so the manage screen / other surfaces
    // pick up the new state next time they render.
    ref.invalidate(pkLinkManagementControllerProvider);
  }

  Future<void> _resume(BuildContext context, WidgetRef ref) async {
    await ref.read(memberRepositoryProvider).resumePluralKitSync(member.id);
    ref.invalidate(pkLinkManagementControllerProvider);
  }

  Future<void> _link(
    BuildContext context,
    WidgetRef ref,
    PkLinkManagementState? state,
  ) async {
    final l10n = context.l10n;
    final unmapped = state?.unmappedPkMembers ?? const <PKMember>[];
    if (unmapped.isEmpty) {
      PrismToast.show(context, message: l10n.pkMappingRowNoCandidatesCaption);
      return;
    }

    final pkPicked = await _pickPkMemberInEditor(
      context: context,
      candidates: unmapped,
      title: l10n.memberEditorPluralKitLinkAction,
    );
    if (!context.mounted || pkPicked == null) return;

    final syncService = ref.read(pluralKitSyncServiceProvider);
    final client = await syncService.buildClientIgnoringMappingGate();
    if (!context.mounted) {
      client?.dispose();
      return;
    }
    if (client == null) {
      PrismToast.error(context, message: l10n.pkLinkManagementOfflineCaption);
      return;
    }
    try {
      final memberRepo = ref.read(memberRepositoryProvider);
      final db = ref.read(databaseProvider);
      final bus = ref.read(pkSyncEventBusProvider);
      final applier = PkMappingApplier(
        members: memberRepo,
        state: PkMappingStateDao(db),
        pushService: const PkPushService(),
        client: client,
        bus: bus,
        syncDao: db.pluralKitSyncDao,
      );
      final resolution = state != null
          ? PkResolutionSnapshot(
              fetchedPkUuids: state.fetchedPkUuids,
              fetchedPkIds: state.fetchedPkIds,
            )
          : null;
      final results = await applier.apply([
        PkLinkDecision(localMemberId: member.id, pkMember: pkPicked),
      ], resolution: resolution);
      if (!context.mounted) return;
      final failure = results.firstWhere(
        (r) => r.outcome == PkApplyOutcome.failed,
        orElse: () => results.first,
      );
      if (failure.outcome == PkApplyOutcome.failed) {
        PrismToast.error(
          context,
          message: failure.error ?? l10n.pkMappingUnknownError,
        );
        return;
      }
      PrismToast.success(
        context,
        message: l10n.memberEditorPluralKitLinkedAs(
          pkPicked.displayName ?? pkPicked.name,
        ),
      );
    } finally {
      client.dispose();
    }
    ref.invalidate(pkLinkManagementControllerProvider);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final theme = Theme.of(context);

    // Re-read the latest member row from the watched provider so the section
    // reflects exclude/resume writes without needing to close and reopen the
    // sheet. Falls back to the constructor-supplied member until the watch
    // resolves.
    final liveMember = ref
        .watch(memberByIdProvider(member.id))
        .maybeWhen(data: (m) => m ?? member, orElse: () => member);

    final stateAsync = ref.watch(pkLinkManagementControllerProvider);
    final state = stateAsync.maybeWhen(data: (s) => s, orElse: () => null);
    final pkConnected = ref.watch(pluralKitSyncProvider).isConnected;
    final pushEnabled = ref.watch(pkSyncDirectionProvider).pushEnabled;

    final hasLink = hasPluralKitLink(liveMember);
    final excluded = liveMember.pluralkitSyncIgnored;
    final resolves =
        state != null &&
        hasResolvablePluralKitLink(
          liveMember,
          fetchedPkUuids: state.fetchedPkUuids,
          fetchedPkIds: state.fetchedPkIds,
        );

    PKMember? resolved;
    if (state != null && hasLink) {
      final uuid = liveMember.pluralkitUuid?.trim();
      if (uuid != null && uuid.isNotEmpty) {
        resolved = state.pkMembersByUuid[uuid];
      }
      final id = liveMember.pluralkitId?.trim();
      if (resolved == null && id != null && id.isNotEmpty) {
        resolved = state.pkMembersById[id];
      }
    }
    final pkName = resolved?.displayName ?? resolved?.name;
    final pkId = liveMember.pluralkitId?.trim().isNotEmpty == true
        ? liveMember.pluralkitId!.trim()
        : liveMember.pluralkitUuid?.trim() ?? '';

    // Pick summary copy. Six states per the plan.
    final String summary;
    if (excluded && hasLink && resolves && pkName != null) {
      summary = l10n.memberEditorPluralKitExcludedLinked(pkName);
    } else if (excluded && hasLink) {
      summary = l10n.memberEditorPluralKitExcludedUnresolved(pkId);
    } else if (excluded) {
      summary = l10n.memberEditorPluralKitExcludedUnlinked;
    } else if (hasLink && resolves && pkName != null) {
      summary = l10n.memberEditorPluralKitLinkedAs(pkName);
    } else if (hasLink) {
      summary = l10n.memberEditorPluralKitLinkedToUnresolved(pkId);
    } else {
      summary = l10n.memberEditorPluralKitNotLinked;
    }

    // Pick action — drives the trailing button.
    Widget? actionButton;
    if (excluded) {
      actionButton = PrismButton(
        key: const ValueKey('memberEditorPluralKitResumeButton'),
        onPressed: () => _resume(context, ref),
        label: l10n.memberEditorPluralKitResumeAction,
        tone: PrismButtonTone.filled,
      );
    } else if (hasLink && !resolves) {
      // Unresolved link, not excluded — exclude is the only safe action
      // before we know what to re-link to. The Manage screen carries the
      // row-level Link UI; we keep the editor sheet focused.
      actionButton = PrismButton(
        key: const ValueKey('memberEditorPluralKitExcludeButton'),
        onPressed: () => _exclude(context, ref),
        label: l10n.memberEditorPluralKitExcludeAction,
        tone: PrismButtonTone.subtle,
      );
    } else if (hasLink) {
      actionButton = PrismButton(
        key: const ValueKey('memberEditorPluralKitExcludeButton'),
        onPressed: () => _exclude(context, ref),
        label: l10n.memberEditorPluralKitExcludeAction,
        tone: PrismButtonTone.subtle,
      );
    } else if (pkConnected && pushEnabled) {
      // Unlinked + connected + push enabled — the only state where Link is
      // the natural next step from the editor sheet.
      actionButton = PrismButton(
        key: const ValueKey('memberEditorPluralKitLinkButton'),
        onPressed: () => _link(context, ref, state),
        label: l10n.memberEditorPluralKitLinkAction,
        tone: PrismButtonTone.filled,
      );
    }

    return PrismSectionCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            l10n.memberEditorPluralKitSection,
            style: theme.textTheme.titleSmall?.copyWith(
              color: theme.colorScheme.primary,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            summary,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          if (actionButton != null) ...[
            const SizedBox(height: 12),
            SizedBox(width: double.infinity, child: actionButton),
          ],
        ],
      ),
    );
  }
}

/// Editor-sheet flavor of the [PkLinkManagementScreen]'s PK-member picker.
/// Wraps the picked PK member up via a synthetic `Member` row so the
/// existing member search sheet can render it without a PK-aware variant.
Future<PKMember?> _pickPkMemberInEditor({
  required BuildContext context,
  required List<PKMember> candidates,
  required String title,
}) async {
  final byKey = <String, PKMember>{
    for (final pk in candidates) '__pk__${pk.uuid}': pk,
  };
  final synthetic = [
    for (final pk in candidates)
      Member(
        id: '__pk__${pk.uuid}',
        name: pk.name,
        displayName: pk.displayName,
        emoji: '',
        createdAt: DateTime.now(),
        pluralkitUuid: pk.uuid,
        pluralkitId: pk.id,
      ),
  ];
  final result = await MemberSearchSheet.showSingle(
    context,
    members: synthetic,
    termPlural: context.l10n.settingsTerminologyOptionMembers,
    title: title,
  );
  if (result is MemberSearchResultSelected) {
    return byKey[result.memberId];
  }
  return null;
}

class _CreatedAtField extends StatelessWidget {
  const _CreatedAtField({required this.date, required this.onPick});

  final DateTime date;
  final Future<void> Function(BuildContext anchorContext) onPick;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    final locale = Localizations.localeOf(context).toString();
    final displayText = DateFormat.yMMMd(locale).format(date);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 4, bottom: 6),
          child: Text(
            l10n.memberCreatedAtLabel,
            style: theme.textTheme.labelMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        Semantics(
          label: '${l10n.memberCreatedAtLabel}, $displayText, tap to change',
          child: Builder(
            builder: (anchorContext) => InkWell(
              onTap: () => onPick(anchorContext),
              borderRadius: BorderRadius.circular(12),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 14,
                ),
                decoration: BoxDecoration(
                  color: theme.colorScheme.surfaceContainerHighest.withValues(
                    alpha: 0.5,
                  ),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  children: [
                    Icon(
                      AppIcons.history,
                      size: 18,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        displayText,
                        style: theme.textTheme.bodyLarge?.copyWith(
                          color: theme.colorScheme.onSurface,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
