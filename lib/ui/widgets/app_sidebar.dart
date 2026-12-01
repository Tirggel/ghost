import 'package:material_ui/material_ui.dart';
import '../../core/constants.dart';

class AppSidebar extends StatelessWidget {

  const AppSidebar({
    super.key,
    this.header,
    required this.body,
    this.footer,
    this.width = 280,
  });
  final Widget? header;
  final Widget body;
  final Widget? footer;
  final double width;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: width,
      decoration: const BoxDecoration(
        color: AppColors.pureBlack,
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final maxFooterHeight = constraints.hasBoundedHeight
              ? (constraints.maxHeight - 210.0)
                  .clamp(120.0, constraints.maxHeight * 0.72)
              : double.infinity;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (header != null) header!,
              Expanded(child: body),
              if (footer != null)
                ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: maxFooterHeight),
                  child: SingleChildScrollView(child: footer!),
                ),
            ],
          );
        },
      ),
    );
  }
}
