import 'package:flutter/material.dart';

import 'header.dart';

class FixedHeader extends StatelessWidget {
  final int selectedTabIndex;
  final Function(int) onTabSelected;
  final VoidCallback? onSearch;
  final VoidCallback? onDownloads;
  final int? homeActionFocus;

  const FixedHeader({
    super.key,
    required this.selectedTabIndex,
    required this.onTabSelected,
    this.onSearch,
    this.onDownloads,
    this.homeActionFocus,
  });

  @override
  Widget build(BuildContext context) {
    return Header(
      selectedTabIndex: selectedTabIndex,
      onTabSelected: onTabSelected,
      onSearch: onSearch,
      onDownloads: onDownloads,
      homeActionFocus: homeActionFocus,
    );
  }
}
