import 'package:balance_sheet/controllers/year_in_review_controller.dart';
import 'package:balance_sheet/screens/year_in_review_screen.dart';
import 'package:balance_sheet/theme/app_palette.dart';
import 'package:balance_sheet/utils/app_haptics.dart';
import 'package:balance_sheet/widgets/year_in_review_backdrop.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

class YearInReviewEntry extends StatelessWidget {
  const YearInReviewEntry({super.key});

  @override
  Widget build(BuildContext context) {
    if (!Get.isRegistered<YearInReviewController>()) {
      return const SizedBox.shrink();
    }
    final p = AppPalette.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: Material(
        color: p.surfaceElevated,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(color: p.mint.withValues(alpha: 0.35)),
        ),
        clipBehavior: Clip.antiAlias,
        child: ListTile(
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
          leading: Icon(Icons.auto_awesome_outlined, color: p.mint),
          title: const Text('Year in Review'),
          subtitle: const Text('Revisit your yearly highlights'),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: () {
            AppHaptics.light();
            Get.to(() => const YearInReviewArchiveScreen());
          },
        ),
      ),
    );
  }
}

/// Seasonal entry floats separately from the Plan hub on Home.
class YearInReviewFloatingButton extends StatelessWidget {
  const YearInReviewFloatingButton({super.key});

  @override
  Widget build(BuildContext context) {
    if (!Get.isRegistered<YearInReviewController>()) {
      return const SizedBox.shrink();
    }
    final controller = Get.find<YearInReviewController>();
    final p = AppPalette.of(context);
    return Obx(() {
      final year = controller.bannerYear.value;
      if (year == null) return const SizedBox.shrink();
      return Tooltip(
        message: 'Your $year in review',
        child: Semantics(
          button: true,
          label: 'Your $year in review',
          child: Material(
            elevation: 6,
            color: p.surface,
            borderRadius: BorderRadius.circular(24),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () {
                AppHaptics.light();
                Get.to(() => YearInReviewScreen(year: year));
              },
              child: SizedBox(
                width: (122 +
                        (MediaQuery.textScalerOf(context).scale(15) - 15) * 4)
                    .clamp(122.0, 200.0),
                height: 58,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    const YearInReviewBackdrop(variant: 0),
                    ExcludeSemantics(
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(Icons.park_rounded, color: p.mint, size: 30),
                          const SizedBox(width: 6),
                          Text('$year',
                              style: Theme.of(context).textTheme.titleSmall),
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
    });
  }
}
