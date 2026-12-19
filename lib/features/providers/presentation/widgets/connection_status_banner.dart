import 'package:flutter/material.dart';

import '../../../../core/models/models.dart';
import '../../../../core/network/network.dart';
import '../../../../core/theme/theme.dart';

/// Material 3 inline banner displaying the outcome of a provider connectivity
/// check, including model count, latency in milliseconds, and sanitized errors.
class ConnectionStatusBanner extends StatelessWidget {
  const ConnectionStatusBanner({
    super.key,
    required this.result,
    this.onDismiss,
    this.compact = false,
  });

  final ConnectionTestResult result;
  final VoidCallback? onDismiss;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colorScheme = theme.colorScheme;
    final bool isDark = colorScheme.brightness == Brightness.dark;

    final Color backgroundColor;
    final Color borderColor;
    final Color accentColor;
    final Color foregroundColor;

    if (result.isSuccess) {
      backgroundColor = isDark
          ? const Color(0xFF22C55E).withAlpha(32)
          : const Color(0xFF15803D).withAlpha(20);
      borderColor = isDark
          ? const Color(0xFF4ADE80).withAlpha(84)
          : const Color(0xFF15803D).withAlpha(72);
      accentColor =
          isDark ? const Color(0xFF4ADE80) : const Color(0xFF15803D);
      foregroundColor =
          isDark ? const Color(0xFFDCFCE7) : const Color(0xFF14532D);
    } else {
      backgroundColor = colorScheme.errorContainer;
      borderColor = colorScheme.error.withAlpha(80);
      accentColor = colorScheme.error;
      foregroundColor = colorScheme.onErrorContainer;
    }

    final String sanitizedRaw =
        AiClientException.sanitizeMessage(result.message);
    final String displayMessage = sanitizedRaw.isNotEmpty
        ? sanitizedRaw
        : (result.isSuccess
            ? 'Connection verified.'
            : 'Connection test failed.');

    final List<Widget> metadataPills = _buildMetadataPills(
      theme: theme,
      foregroundColor: foregroundColor,
      accentColor: accentColor,
    );

    return Semantics(
      liveRegion: true,
      child: Container(
        width: double.infinity,
        padding: EdgeInsets.all(compact ? 12 : 14),
        decoration: BoxDecoration(
          color: backgroundColor,
          borderRadius: BorderRadius.circular(AppTheme.radiusMedium),
          border: Border.all(color: borderColor),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.only(top: 1),
              child: Icon(
                result.isSuccess
                    ? Icons.check_circle_outline
                    : Icons.error_outline,
                size: compact ? 18 : 20,
                color: accentColor,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Text(
                    result.isSuccess
                        ? 'Connection verified'
                        : 'Connection failed',
                    style: theme.textTheme.titleSmall?.copyWith(
                      color: foregroundColor,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    displayMessage,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: foregroundColor.withAlpha(230),
                    ),
                  ),
                  if (metadataPills.isNotEmpty) ...<Widget>[
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: metadataPills,
                    ),
                  ],
                ],
              ),
            ),
            if (onDismiss != null) ...<Widget>[
              const SizedBox(width: 4),
              IconButton(
                onPressed: onDismiss,
                tooltip: 'Dismiss',
                icon: Icon(
                  Icons.close,
                  size: 18,
                  color: foregroundColor,
                ),
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints(
                  minWidth: 32,
                  minHeight: 32,
                ),
                padding: EdgeInsets.zero,
              ),
            ],
          ],
        ),
      ),
    );
  }

  List<Widget> _buildMetadataPills({
    required ThemeData theme,
    required Color foregroundColor,
    required Color accentColor,
  }) {
    final List<Widget> pills = <Widget>[];
    final int? modelCount = result.modelCount;
    final Duration? latency = result.latency;
    final int? statusCode = result.statusCode;

    if (modelCount != null) {
      final String label =
          modelCount == 1 ? '1 model' : '$modelCount models';
      pills.add(
        _StatusMetadataPill(
          icon: Icons.memory_outlined,
          label: label,
          foregroundColor: foregroundColor,
          accentColor: accentColor,
          textStyle: theme.textTheme.labelSmall,
        ),
      );
    }

    if (latency != null) {
      pills.add(
        _StatusMetadataPill(
          icon: Icons.speed_outlined,
          label: '${latency.inMilliseconds} ms',
          foregroundColor: foregroundColor,
          accentColor: accentColor,
          textStyle: theme.textTheme.labelSmall,
        ),
      );
    }

    if (!result.isSuccess && statusCode != null) {
      pills.add(
        _StatusMetadataPill(
          icon: Icons.http_outlined,
          label: 'HTTP $statusCode',
          foregroundColor: foregroundColor,
          accentColor: accentColor,
          textStyle: theme.textTheme.labelSmall,
        ),
      );
    }

    return pills;
  }
}

class _StatusMetadataPill extends StatelessWidget {
  const _StatusMetadataPill({
    required this.icon,
    required this.label,
    required this.foregroundColor,
    required this.accentColor,
    required this.textStyle,
  });

  final IconData icon;
  final String label;
  final Color foregroundColor;
  final Color accentColor;
  final TextStyle? textStyle;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: accentColor.withAlpha(24),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(icon, size: 13, color: foregroundColor),
          const SizedBox(width: 4),
          Text(
            label,
            style: textStyle?.copyWith(
              color: foregroundColor,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}
