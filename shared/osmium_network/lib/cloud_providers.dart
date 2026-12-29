import 'package:flutter/widgets.dart';

class CloudProviders extends StatelessWidget {
  const CloudProviders({
    super.key,
    required this.label,
    required this.lambda,
    required this.conjunction,
    required this.aliyun,
    required this.style,
  });

  final String label;
  final String lambda;
  final String conjunction;
  final String aliyun;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    final providerStyle = style.copyWith(fontWeight: FontWeight.w600);
    return DefaultTextStyle(
      style: style,
      child: Wrap(
        alignment: WrapAlignment.center,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 5,
        runSpacing: 4,
        children: [
          Text(label),
          Text(lambda, style: providerStyle),
          Text(conjunction),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Image.asset(
                'assets/images/aliyun.png',
                width: 16,
                height: 13,
                excludeFromSemantics: true,
              ),
              const SizedBox(width: 4),
              Text(aliyun, style: providerStyle),
            ],
          ),
        ],
      ),
    );
  }
}
