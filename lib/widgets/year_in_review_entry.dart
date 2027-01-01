import 'package:balance_sheet/controllers/year_in_review_controller.dart';
import 'package:balance_sheet/screens/year_in_review_screen.dart';
import 'package:balance_sheet/theme/app_palette.dart';
import 'package:balance_sheet/utils/app_haptics.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

class YearInReviewEntry extends StatelessWidget {
  const YearInReviewEntry({super.key, this.seasonal = false});

  final bool seasonal;

  @override
  Widget build(BuildContext context) {
    if (!Get.isRegistered<YearInReviewController>()) {
      return const SizedBox.shrink();
    }
    final controller = Get.find<YearInReviewController>();
    final p = AppPalette.of(context);
    return Obx(() {
      final year = controller.bannerYear.value;
      if (seasonal && year == null) return const SizedBox.shrink();
      return Padding(
        padding: EdgeInsets.only(top: seasonal ? 18 : 0, bottom: 18),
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
            title: Text(seasonal ? 'Your $year in review' : 'Year in Review'),
            subtitle: Text(seasonal
                ? 'Explore the story of your year'
                : 'Revisit your yearly highlights'),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () {
              AppHaptics.light();
              Get.to(() => seasonal
                  ? YearInReviewScreen(year: year!)
                  : const YearInReviewArchiveScreen());
            },
          ),
        ),
      );
    });
  }
}
