import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

// LaunchScreen, Flutter and STMini share one text-free image.
const launchArtwork =
    'ios/Runner/Assets.xcassets/LaunchImage.imageset/LaunchImage.png';
const webLaunchImages = {'default': launchArtwork};

class WebLaunchSplash extends StatelessWidget {
  const WebLaunchSplash({super.key});

  @override
  Widget build(BuildContext context) => AnnotatedRegion<SystemUiOverlayStyle>(
    value: SystemUiOverlayStyle.dark,
    child: SizedBox.expand(
      child: Image.asset(
        launchArtwork,
        fit: BoxFit.cover,
        excludeFromSemantics: true,
      ),
    ),
  );
}
