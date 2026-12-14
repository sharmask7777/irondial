// Flutter 3.50 replaces package:flutter/material.dart with
// material_ui (same widget library, new package); see pubspec.yaml.
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../features/dashboard/dashboard_screen.dart';
import '../features/workout_player/workout_player_screen.dart';

/// App navigation (SPEC §6): four bottom-nav tabs —
/// Today (`/`), Analytics (`/analytics`), History (`/history`) and
/// Settings (`/settings`) — plus the full-screen Active Workout
/// Player (`/workout/:sessionId`) pushed outside the shell so it has
/// no bottom bar. Task 9 replaced the Today/workout placeholders
/// with real features; Analytics/History/Settings placeholders
/// below remain for Task 10.
final routerProvider = Provider<GoRouter>((ref) => createAppRouter());

/// Builds a fresh [GoRouter] (a new instance per ProviderScope, so
/// tests pumping the app repeatedly do not share navigation state).
GoRouter createAppRouter() {
  return GoRouter(
    initialLocation: '/',
    errorBuilder: (context, state) => Scaffold(
      appBar: AppBar(title: const Text('IronDial')),
      body: Center(child: Text('Route not found: ${state.uri}')),
    ),
    routes: [
      StatefulShellRoute.indexedStack(
        builder: (context, state, navigationShell) =>
            _AppShell(navigationShell: navigationShell),
        branches: [
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/',
                builder: (context, state) => const DashboardScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/analytics',
                builder: (context, state) => const AnalyticsPlaceholderScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/history',
                builder: (context, state) => const HistoryPlaceholderScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/settings',
                builder: (context, state) => const SettingsPlaceholderScreen(),
              ),
            ],
          ),
        ],
      ),
      GoRoute(
        path: '/workout/:sessionId',
        pageBuilder: (context, state) => MaterialPage<void>(
          fullscreenDialog: true,
          child: WorkoutPlayerScreen(
            sessionId: state.pathParameters['sessionId'] ?? '',
            templateId: state.uri.queryParameters['templateId'],
            express: state.uri.queryParameters['express'] == 'true'
                ? true
                : state.uri.queryParameters.containsKey('express')
                ? false
                : null,
            isDeload: state.uri.queryParameters['deload'] == 'true'
                ? true
                : state.uri.queryParameters.containsKey('deload')
                ? false
                : null,
          ),
        ),
      ),
    ],
  );
}

/// Scaffold owning the bottom navigation bar for the four tabs.
class _AppShell extends StatelessWidget {
  const _AppShell({required this.navigationShell});

  final StatefulNavigationShell navigationShell;

  static const _destinations = <NavigationDestination>[
    NavigationDestination(icon: Icon(Icons.fitness_center), label: 'Today'),
    NavigationDestination(icon: Icon(Icons.bar_chart), label: 'Analytics'),
    NavigationDestination(icon: Icon(Icons.history), label: 'History'),
    NavigationDestination(icon: Icon(Icons.settings), label: 'Settings'),
  ];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: navigationShell,
      bottomNavigationBar: NavigationBar(
        selectedIndex: navigationShell.currentIndex,
        onDestinationSelected: (index) {
          navigationShell.goBranch(
            index,
            initialLocation: index == navigationShell.currentIndex,
          );
        },
        destinations: _destinations,
      ),
    );
  }
}

/// Placeholder for Visual Analytics (SPEC §6 screen 3; Task 10).
class AnalyticsPlaceholderScreen extends StatelessWidget {
  const AnalyticsPlaceholderScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Analytics')),
      body: const Center(child: Text('Analytics placeholder')),
    );
  }
}

/// Placeholder for History & Portability (SPEC §6 screen 4; Task 10).
class HistoryPlaceholderScreen extends StatelessWidget {
  const HistoryPlaceholderScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('History')),
      body: const Center(child: Text('History placeholder')),
    );
  }
}

/// Placeholder for Equipment & Program Settings (SPEC §6 screen 5; Task 10).
class SettingsPlaceholderScreen extends StatelessWidget {
  const SettingsPlaceholderScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: const Center(child: Text('Settings placeholder')),
    );
  }
}
