import 'package:flutter/material.dart';

/// Compact layout avoids SnackBarAction's large default horizontal margins.
class AppNotice extends SnackBar {
  AppNotice({super.key, required String message, SnackBarAction? action})
    : super(
        duration: const Duration(seconds: 5),
        persist: false,
        showCloseIcon: false,
        backgroundColor: const Color(0xFFFCFBF8),
        elevation: 2,
        padding: const EdgeInsets.only(left: 14, right: 4, top: 4, bottom: 4),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: const BorderSide(color: Color(0xFFE4DFD6)),
        ),
        content: Builder(
          builder: (context) => Row(
            children: [
              Expanded(
                child: Text(
                  message,
                  style: const TextStyle(
                    fontSize: 13,
                    height: 1.4,
                    letterSpacing: 0,
                    fontWeight: FontWeight.w400,
                    color: Color(0xFF403C35),
                  ),
                ),
              ),
              if (action != null)
                TextButton(
                  style: TextButton.styleFrom(
                    foregroundColor: const Color(0xFF705841),
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    minimumSize: const Size(40, 40),
                    textStyle: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  onPressed: () {
                    ScaffoldMessenger.of(context).hideCurrentSnackBar();
                    action.onPressed();
                  },
                  child: Text(action.label),
                ),
              IconButton(
                tooltip: '关闭提示',
                constraints: const BoxConstraints(minWidth: 40, minHeight: 40),
                padding: EdgeInsets.zero,
                icon: const Icon(
                  Icons.close,
                  size: 17,
                  color: Color(0xFF837C71),
                ),
                onPressed: () =>
                    ScaffoldMessenger.of(context).hideCurrentSnackBar(),
              ),
            ],
          ),
        ),
      );
}
