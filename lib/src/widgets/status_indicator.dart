import 'package:flutter/material.dart';

/// Shows message delivery status as an icon
class StatusIndicator extends StatelessWidget {
  final String status;
  final Color? color;

  const StatusIndicator({
    super.key,
    required this.status,
    this.color,
  });

  @override
  Widget build(BuildContext context) {
    final iconColor = color ?? Theme.of(context).colorScheme.outline;
    const size = 14.0;

    switch (status) {
      case 'sending':
        return Icon(Icons.access_time, size: size, color: iconColor);
      case 'sent':
        return Icon(Icons.check, size: size, color: iconColor);
      case 'delivered':
        return Icon(Icons.done_all, size: size, color: iconColor);
      case 'read':
        return Icon(Icons.done_all, size: size, color: Colors.blue);
      case 'failed':
        return Icon(Icons.error_outline, size: size, color: Colors.red);
      default:
        return Icon(Icons.help_outline, size: size, color: iconColor);
    }
  }
}
