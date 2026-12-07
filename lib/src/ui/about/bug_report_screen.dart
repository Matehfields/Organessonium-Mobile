import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../config/app_links.dart';
import '../../l10n/app_strings.dart';
import '../../services/debug_log_service.dart';

class BugReportScreen extends StatefulWidget {
  const BugReportScreen({this.diagnostics, this.shareReport, super.key})
    : _sheet = false;

  const BugReportScreen.sheet({this.diagnostics, this.shareReport, super.key})
    : _sheet = true;

  final DebugLogService? diagnostics;
  final Future<ShareResult> Function(ShareParams)? shareReport;
  final bool _sheet;

  @override
  State<BugReportScreen> createState() => _BugReportScreenState();
}

class _BugReportScreenState extends State<BugReportScreen> {
  final _form = GlobalKey<FormState>();
  final _description = TextEditingController();
  bool _openingEmail = false;
  bool _reviewingDiagnostics = false;
  bool _reportAccepted = false;

  Future<void> _reviewDiagnostics(AppLocalizations strings) async {
    final log = widget.diagnostics ?? DebugLogService.instance;
    FocusScope.of(context).unfocus();
    setState(() => _reviewingDiagnostics = true);
    try {
      final report = await log.reportText();
      if (!mounted) return;
      final consent = await showDialog<bool>(
        context: context,
        builder: (_) => _DiagnosticReview(report: report),
      );
      if (consent != true || !mounted) return;
      final box = context.findRenderObject() as RenderBox;
      await (widget.shareReport ?? SharePlus.instance.share)(
        ShareParams(
          files: [XFile.fromData(utf8.encode(report), mimeType: 'text/plain')],
          fileNameOverrides: const ['organessonium-diagnostics.txt'],
          sharePositionOrigin: box.localToGlobal(Offset.zero) & box.size,
        ),
      );
    } catch (error, stack) {
      await log.log('diagnostics.export', error: error, stackTrace: stack);
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(strings.diagnosticOpenFailed)));
    } finally {
      if (mounted) setState(() => _reviewingDiagnostics = false);
    }
  }

  Future<void> _openEmail(AppLocalizations strings) async {
    if (_openingEmail || !_form.currentState!.validate()) return;
    FocusScope.of(context).unfocus();
    setState(() => _openingEmail = true);
    final subject = Uri.encodeComponent(
      strings.reportEmailSubject(strings.appName, strings.reportBug),
    );
    final body = Uri.encodeComponent(_description.text.trim());
    final uri = Uri(
      scheme: 'mailto',
      path: AppLinks.supportEmail,
      query: 'subject=$subject&body=$body',
    );
    var opened = false;
    try {
      opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      // Keep the description available when there is no email handler.
    }
    if (!mounted) return;
    setState(() => _openingEmail = false);
    if (!opened) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(strings.couldNotOpenReportEmail)));
    }
  }

  @override
  void dispose() {
    _description.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    if (widget._sheet) {
      return Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.68,
          ),
          child: SafeArea(
            top: false,
            child: _reportAccepted
                ? _buildForm(strings)
                : _buildPrompt(strings),
          ),
        ),
      );
    }
    return Scaffold(
      appBar: AppBar(title: Text(strings.reportBug)),
      body: SafeArea(child: _buildForm(strings)),
    );
  }

  Widget _buildPrompt(AppLocalizations strings) {
    final theme = Theme.of(context);
    return ListView(
      shrinkWrap: true,
      padding: const EdgeInsets.fromLTRB(24, 8, 24, 12),
      children: [
        Text(
          strings.reportPromptTitle,
          textAlign: TextAlign.center,
          style: theme.textTheme.titleLarge,
        ),
        const SizedBox(height: 12),
        Text(
          strings.reportPromptBody,
          textAlign: TextAlign.center,
          style: theme.textTheme.bodyMedium,
        ),
        const SizedBox(height: 20),
        FilledButton(
          onPressed: () => setState(() => _reportAccepted = true),
          child: Text(strings.reportPromptAccept),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(strings.reportPromptDismiss),
        ),
      ],
    );
  }

  Widget _buildForm(AppLocalizations strings) {
    return Form(
      key: _form,
      child: ListView(
        shrinkWrap: widget._sheet,
        padding: widget._sheet
            ? const EdgeInsets.fromLTRB(24, 8, 24, 24)
            : const EdgeInsets.all(24),
        children: [
          if (widget._sheet) ...[
            Text(
              strings.reportBug,
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 12),
          ],
          SelectableText(AppLinks.supportEmail),
          const SizedBox(height: 16),
          Text(strings.bugReportDescription),
          const SizedBox(height: 12),
          TextFormField(
            controller: _description,
            decoration: const InputDecoration(border: OutlineInputBorder()),
            minLines: 5,
            maxLines: 8,
            validator: (value) => value == null || value.trim().isEmpty
                ? strings.bugReportRequired
                : null,
          ),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: _openingEmail ? null : () => _openEmail(strings),
            icon: const Icon(Icons.mail_outline),
            label: Text(strings.openReportEmail),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: _reviewingDiagnostics
                ? null
                : () => _reviewDiagnostics(strings),
            icon: const Icon(Icons.description_outlined),
            label: Text(strings.diagnosticReview),
          ),
        ],
      ),
    );
  }
}

class _DiagnosticReview extends StatefulWidget {
  const _DiagnosticReview({required this.report});

  final String report;

  @override
  State<_DiagnosticReview> createState() => _DiagnosticReviewState();
}

class _DiagnosticReviewState extends State<_DiagnosticReview> {
  bool _consent = false;

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    return AlertDialog(
      title: Text(strings.diagnosticShareTitle),
      content: SizedBox(
        width: 520,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: SingleChildScrollView(
                child: SelectableText(widget.report),
              ),
            ),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              value: _consent,
              onChanged: (value) => setState(() => _consent = value == true),
              title: Text(strings.diagnosticShareConsent),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(strings.cancel),
        ),
        FilledButton(
          onPressed: _consent ? () => Navigator.of(context).pop(true) : null,
          child: Text(strings.share),
        ),
      ],
    );
  }
}
