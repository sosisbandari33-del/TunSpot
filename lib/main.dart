import 'package:flutter/material.dart';
import 'ui/screens/home_screen.dart';
import 'ui/widgets/glass_card.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const TunSpotApp());
}

class TunSpotApp extends StatelessWidget {
  const TunSpotApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'TunSpot — VPN Hotspot Share',
      debugShowCheckedModeBanner: false,
      themeMode: ThemeMode.dark,
      darkTheme: ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        scaffoldBackgroundColor: TunSpotColors.bgDark,
        colorScheme: ColorScheme.fromSeed(
          seedColor: TunSpotColors.accentOrange,
          brightness: Brightness.dark,
          primary: TunSpotColors.accentOrange,
          secondary: TunSpotColors.accentCyan,
        ),
      ),
      home: const HomeScreen(),
    );
  }
}
