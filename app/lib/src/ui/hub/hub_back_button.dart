import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../theme.dart';

/// Leaves a game hub for the game picker (`/`): pops when the picker is
/// underneath (the hubs are child routes of `/`), else goes to `/`.
void leaveHub(BuildContext context) {
  final navigator = Navigator.of(context);
  if (navigator.canPop()) {
    navigator.pop();
  } else {
    GoRouter.maybeOf(context)?.go('/');
  }
}

/// A hub's body inside the safe area, with a back button to the game picker
/// in the top-left corner (over the body, so the body keeps its full size).
class HubBackStack extends StatelessWidget {
  const HubBackStack({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => SafeArea(
    child: Stack(
      children: [
        Positioned.fill(child: child),
        Positioned(
          top: 4,
          left: 4,
          child: BackButton(
            key: const ValueKey('hub-back'),
            color: Royal.gold,
            onPressed: () => leaveHub(context),
          ),
        ),
      ],
    ),
  );
}
