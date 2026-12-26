import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_plurality/shared/extensions/app_localizations_extension.dart';

import 'package:prism_plurality/core/mutations/field_patch.dart';
import 'package:prism_plurality/core/mutations/mutation_result.dart';
import 'package:prism_plurality/domain/models/models.dart';
import 'package:prism_plurality/features/fronting/models/update_fronting_session_patch.dart';
import 'package:prism_plurality/features/fronting/providers/fronting_providers.dart';
import 'package:prism_plurality/features/fronting/utils/sleep_quality_l10n.dart';
import 'package:prism_plurality/shared/utils/modal_insets.dart';
import 'package:prism_plurality/shared/widgets/prism_glass_icon_button.dart';
import 'package:prism_plurality/shared/widgets/prism_select.dart';
import 'package:prism_plurality/shared/widgets/prism_sheet.dart';
import 'package:prism_plurality/shared/widgets/prism_surface.dart';
import 'package:prism_plurality/shared/widgets/prism_switch_row.dart';
import 'package:prism_plurality/shared/widgets/prism_text_field.dart';
import 'package:prism_plurality/shared/widgets/prism_toast.dart';
import 'package:prism_plurality/shared/theme/app_icons.dart';
import 'package:prism_plurality/shared/widgets/prism_datetime_pills.dart';
import 'package:prism_plurality/shared/widgets/unsaved_changes_guard.dart';

/// Full-screen editor for an existing sleep session.
class EditSleepSheet extends ConsumerStatefulWidget {
  const EditSleepSheet({
    super.key,
    required this.session,
    required this.scrollController,
  });

  final FrontingSession session;
  final ScrollController scrollController;

  static Future<bool?> show(BuildContext context, FrontingSession session) {
    return PrismSheet.showFullScreen<bool>(
      context: context,
      builder: (context, scrollController) =>
          EditSleepSheet(session: session, scrollController: scrollController),
    );
  }

  @override
  ConsumerState<EditSleepSheet> createState() => _EditSleepSheetState();
}

class _EditSleepSheetState extends ConsumerState<EditSleepSheet> {
  late DateTime _startTime;
  DateTime? _endTime;
  late bool _isActive;
  late SleepQuality _quality;
  final _notesController = TextEditingController();
  bool _saving = false;
  bool _loaded = false;

  bool get _isDirty {
    if (!_loaded) return false;
    final session = widget.session;
    return _startTime != session.startTime ||
        _endTime != session.endTime ||
        _isActive != session.isActive ||
        _quality != (session.quality ?? SleepQuality.unknown) ||
        _notesController.text != (session.notes ?? '');
  }

  @override
  void dispose() {
    _notesController.dispose();
    super.dispose();
  }

  void _initFromSession(FrontingSession session) {
    if (_loaded) return;
    _loaded = true;
    _startTime = session.startTime;
    _endTime = session.endTime;
    _isActive = session.isActive;
    _quality = session.quality ?? SleepQuality.unknown;
    _notesController.text = session.notes ?? '';
  }

  // Date/time editing is handled inline by PrismDateTimePills.

  Future<void> _save() async {
    if (_saving) return;
    final notes = _notesController.text.trim();
    final endTime = _isActive ? null : (_endTime ?? DateTime.now());

    if (endTime != null && !endTime.isAfter(_startTime)) {
      if (!mounted) return;
      PrismToast.error(
        context,
        message: context.l10n.frontingEndTimeMustBeAfterStart,
      );
      return;
    }

    final mutationService = ref.read(frontingMutationServiceProvider);

    // Per per-member-sessions refactor (§3.3): cross-member overlaps are valid
    // in the new model, so the previous validation/edit-guard pipeline (which
    // existed to fan out trim/merge/cancel resolutions on cross-member overlap)
    // no longer runs here. Sleep edits write through directly; the validation
    // sanitizer surfaces self-overlap as a soft warning out-of-band.
    final patch = UpdateFrontingSessionPatch(
      startTime: _startTime != widget.session.startTime
          ? FieldPatch.value(_startTime)
          : const FieldPatch.absent(),
      endTime: _isActive
          ? (widget.session.endTime != null
                ? const FieldPatch.value(null)
                : const FieldPatch.absent())
          : (_endTime != widget.session.endTime
                ? FieldPatch.value(endTime)
                : const FieldPatch.absent()),
      notes: notes != (widget.session.notes ?? '')
          ? FieldPatch.value(notes.isEmpty ? null : notes)
          : const FieldPatch.absent(),
    );

    setState(() => _saving = true);

    try {
      if (!patch.isEmpty) {
        final result = await mutationService.updateSession(
          widget.session.id,
          patch,
        );
        if (result case MutationFailure(:final failure)) throw failure;
      }
      if (_quality != (widget.session.quality ?? SleepQuality.unknown)) {
        final result = await mutationService.updateSleepQuality(
          widget.session.id,
          _quality,
        );
        if (result case MutationFailure(:final failure)) throw failure;
      }
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) {
        PrismToast.error(
          context,
          message: context.l10n.frontingErrorSavingSleepSession(e),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    _initFromSession(widget.session);

    return ListenableBuilder(
      listenable: _notesController,
      builder: (context, _) => UnsavedChangesGuard<bool>(
        hasUnsavedChanges: _isDirty,
        child: Column(
          children: [
            PrismSheetTopBar(
              title: context.l10n.frontingEditSleepTitle,
              trailing: PrismGlassIconButton(
                icon: AppIcons.check,
                tooltip: context.l10n.save,
                onPressed: _saving ? null : _save,
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: ListView(
                controller: widget.scrollController,
                padding: EdgeInsets.fromLTRB(
                  24,
                  24,
                  24,
                  24 + modalBottomInsetOf(context),
                ),
                children: [
                  PrismSurface(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(
                              AppIcons.bedtimeRounded,
                              color: theme.colorScheme.tertiary,
                            ),
                            const SizedBox(width: 8),
                            Text(
                              context.l10n.frontingEditSleepLabel,
                              style: theme.textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        PrismSwitchRow(
                          title: context.l10n.frontingStillSleeping,
                          subtitle: context.l10n.frontingStillSleepingSubtitle,
                          value: _isActive,
                          onChanged: (value) {
                            setState(() {
                              _isActive = value;
                              if (value) {
                                _endTime = null;
                              } else {
                                _endTime ??= DateTime.now();
                              }
                            });
                          },
                        ),
                        const Divider(height: 24),
                        PrismDateTimePills(
                          label: context.l10n.frontingStart,
                          dateTime: _startTime,
                          firstDate: DateTime(2020),
                          lastDate: DateTime.now(),
                          onChanged: (dt) => setState(() => _startTime = dt),
                        ),
                        if (!_isActive) ...[
                          const SizedBox(height: 16),
                          PrismDateTimePills(
                            label: context.l10n.frontingEnd,
                            dateTime: _endTime,
                            firstDate: _startTime,
                            lastDate: DateTime.now(),
                            placeholder: 'Tap to set',
                            onChanged: (dt) => setState(() {
                              _endTime = dt;
                              _isActive = false;
                            }),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  PrismSurface(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          context.l10n.frontingInfoQuality,
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 12),
                        PrismSelect<SleepQuality>(
                          value: _quality,
                          labelText: context.l10n.frontingSleepQualityLabel,
                          enabled: !_saving,
                          items: SleepQuality.values
                              .map(
                                (quality) => PrismSelectItem(
                                  value: quality,
                                  label: quality == SleepQuality.unknown
                                      ? context.l10n.frontingInfoQualityUnrated
                                      : quality.localizedLabel(context.l10n),
                                ),
                              )
                              .toList(),
                          onChanged: (value) {
                            if (value == null) return;
                            setState(() => _quality = value);
                          },
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  PrismTextField(
                    controller: _notesController,
                    labelText: context.l10n.frontingNotes,
                    hintText: context.l10n.frontingEditSleepNotesHint,
                    maxLines: 4,
                    minLines: 2,
                    textCapitalization: TextCapitalization.sentences,
                  ),
                  const SizedBox(height: 24),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
