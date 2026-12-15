// Flutter 3.50 replaces package:flutter/material.dart with
// material_ui (same widget library, new package); see pubspec.yaml.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../features/analytics/analytics_screen.dart';
import '../features/dashboard/dashboard_screen.dart';
import '../features/history/history_screen.dart';
import '../features/settings/settings_screen.dart';
import '../features/tracker/tracker_screen.dart';
import '../features/workout_player/workout_player_screen.dart';

/// App navigation (SPEC §6): five bottom-nav tabs —
/// Today (`/`), Analytics (`/analytics`), History (`/history`),
/// Settings (`/settings`) and Tracker (`/tracker`) — plus the
/// full-screen Active Workout Player (`/workout/:sessionId`) pushed
/// outside the shell so it has no bottom bar. All screens are real
/// features (Tasks 9–10, tracker Task 7).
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
                builder: (context, state) => const AnalyticsScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/history',
                builder: (context, state) => const HistoryScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/settings',
                builder: (context, state) => const SettingsScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/tracker',
                builder: (context, state) => const TrackerScreen(),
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
            volumeTrim: state.uri.queryParameters['trim'] == 'true'
                ? true
                : state.uri.queryParameters.containsKey('trim')
                ? false
                : null,
          ),
        ),
      ),
    ],
  );
}

/// Scaffold owning the bottom navigation bar for the five tabs.
class _AppShell extends StatelessWidget {
  const _AppShell({required this.navigationShell});

  final StatefulNavigationShell navigationShell;

  static const _destinations = <NavigationDestination>[
    NavigationDestination(icon: Icon(Icons.fitness_center), label: 'Today'),
    NavigationDestination(icon: Icon(Icons.bar_chart), label: 'Analytics'),
    NavigationDestination(icon: Icon(Icons.history), label: 'History'),
    NavigationDestination(icon: Icon(Icons.settings), label: 'Settings'),
    NavigationDestination(icon: Icon(Icons.favorite_border), label: 'Tracker'),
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
