import 'package:flutter/material.dart';

/// The vTorrent app mark, shared by the in-app logo spots. The artwork already
/// includes rounded corners on a transparent background.
class VTorrentLogo extends StatelessWidget {
  const VTorrentLogo({super.key, this.size = 32});

  final double size;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'vTorrent',
      image: true,
      child: Image.asset(
        'assets/branding/app_logo.png',
        width: size,
        height: size,
        fit: BoxFit.contain,
        filterQuality: FilterQuality.high,
      ),
    );
  }
}
