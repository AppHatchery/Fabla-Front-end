import 'package:flutter/material.dart';

import '../../../../theme/custom_colors.dart';
import '../../../../theme/custom_typography.dart';

/// The white speech bubble Fabio talks in, drawn to match the bubbles that
/// are baked into the onboarding Rive animations (name, notifications), for
/// pages whose animation has no bubble of its own.
class FabioSpeechBubble extends StatelessWidget {
  final String text;

  const FabioSpeechBubble({super.key, required this.text});

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Fabio says: $text',
      excludeSemantics: true,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        decoration: BoxDecoration(
          color: CustomColors.fillWhite,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: CustomColors.productBorderNormal),
        ),
        child: Text(
          text,
          style: CustomTypography()
              .bodyLarge(color: CustomColors.textNormalContent),
        ),
      ),
    );
  }
}
