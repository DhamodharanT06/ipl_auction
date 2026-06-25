import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ipl_auction_game/models/room_player_model.dart';
import 'package:ipl_auction_game/providers/app_providers.dart';
import 'package:ipl_auction_game/providers/room_controller.dart';
import 'package:ipl_auction_game/screens/home_screen.dart';
import 'package:ipl_auction_game/widgets/glass_card.dart';
import 'package:ipl_auction_game/widgets/podium_card.dart';

class LeaderboardScreen extends ConsumerWidget {
  const LeaderboardScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final room = ref.watch(roomControllerProvider).value;

    ref.listen(roomControllerProvider, (previous, next) {
      if (previous?.value != null && next.value == null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!context.mounted) {
            return;
          }
          Navigator.of(context).pushAndRemoveUntil(
            MaterialPageRoute(builder: (_) => const HomeScreen()),
            (route) => false,
          );
        });
      }
    });

    if (room == null) {
      return const Scaffold(body: Center(child: Text('No results found')));
    }

    return Scaffold(
      appBar: AppBar(title: const Text('🏆 Leaderboard')),
      body: FutureBuilder<List<RoomPlayerModel>>(
        future: ref.read(databaseServiceProvider).getRoomPlayers(room.roomId),
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }

          final rawPlayers = snapshot.data ?? const <RoomPlayerModel>[];

          // ✅ FIX: Rank by amount actually spent in the auction (starting
          // purse minus remaining budget), not by arbitrary list order.
          // Whoever builds the most expensive/strongest squad ranks higher.
          const startingPurse = 1000;
          final players = [...rawPlayers]..sort((a, b) {
              final spentA = startingPurse - a.budget;
              final spentB = startingPurse - b.budget;
              return spentB.compareTo(spentA);
            });

          final top = players.take(3).toList();

          return SingleChildScrollView(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                children: [
                  _FadeSlideIn(
                    delay: const Duration(milliseconds: 0),
                    child: GlassCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              const Icon(Icons.emoji_events, color: Colors.amber),
                              const SizedBox(width: 8),
                              Text('Auction Summary', style: Theme.of(context).textTheme.titleLarge),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Text('Room code: ${room.roomCode}'),
                          Text('Players joined: ${players.length}/${room.maxPlayers}'),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  if (top.isNotEmpty)
                    _FadeSlideIn(
                      delay: const Duration(milliseconds: 150),
                      child: SizedBox(
                        height: 190,
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            if (top.length > 1)
                              Expanded(
                                child: _AnimatedPodiumSlot(
                                  delay: const Duration(milliseconds: 500),
                                  child: PodiumCard(
                                    name: top[1].username,
                                    points: (startingPurse - top[1].budget).toDouble(),
                                    rank: 2,
                                  ),
                                ),
                              )
                            else
                              const Spacer(),
                            Expanded(
                              child: _AnimatedPodiumSlot(
                                delay: const Duration(milliseconds: 250),
                                child: PodiumCard(
                                  name: top[0].username,
                                  points: (startingPurse - top[0].budget).toDouble(),
                                  rank: 1,
                                ),
                              ),
                            ),
                            if (top.length > 2)
                              Expanded(
                                child: _AnimatedPodiumSlot(
                                  delay: const Duration(milliseconds: 650),
                                  child: PodiumCard(
                                    name: top[2].username,
                                    points: (startingPurse - top[2].budget).toDouble(),
                                    rank: 3,
                                  ),
                                ),
                              )
                            else
                              const Spacer(),
                          ],
                        ),
                      ),
                    ),
                  const SizedBox(height: 16),
                  GlassCard(
                    padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
                          child: Row(
                            children: [
                              const SizedBox(width: 30, child: Text('#', style: TextStyle(fontWeight: FontWeight.w700))),
                              const Expanded(child: Text('Player', style: TextStyle(fontWeight: FontWeight.w700))),
                              const SizedBox(width: 70, child: Text('Spent', style: TextStyle(fontWeight: FontWeight.w700))),
                              const SizedBox(width: 70, child: Text('Team', style: TextStyle(fontWeight: FontWeight.w700))),
                            ],
                          ),
                        ),
                        const Divider(height: 1),
                        if (players.isEmpty)
                          const Padding(
                            padding: EdgeInsets.all(24),
                            child: Center(child: Text('No players in this room')),
                          )
                        else
                          ...List.generate(players.length, (i) {
                            final player = players[i];
                            final spent = startingPurse - player.budget;
                            return _FadeSlideIn(
                              delay: Duration(milliseconds: 300 + (i * 60)),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
                                child: Row(
                                  children: [
                                    SizedBox(
                                      width: 30,
                                      child: Text(
                                        '#${i + 1}',
                                        style: TextStyle(
                                          fontWeight: FontWeight.w800,
                                          color: i < 3 ? Colors.amber : null,
                                        ),
                                      ),
                                    ),
                                    Expanded(
                                      child: Text(
                                        player.username,
                                        style: const TextStyle(fontWeight: FontWeight.w600),
                                      ),
                                    ),
                                    SizedBox(
                                      width: 70,
                                      child: Text('₹${spent}L', style: const TextStyle(color: Colors.lime)),
                                    ),
                                    SizedBox(
                                      width: 70,
                                      child: Text(
                                        player.teamName == null || player.teamName!.isEmpty
                                            ? 'No team'
                                            : player.teamName!,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            );
                          }),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Simple reusable fade + slide-up entrance animation used to stagger
/// leaderboard rows and cards so the screen feels alive instead of
/// popping in all at once.
class _FadeSlideIn extends StatelessWidget {
  const _FadeSlideIn({required this.child, this.delay = Duration.zero});

  final Widget child;
  final Duration delay;

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 450),
      curve: Curves.easeOutCubic,
      builder: (context, value, child) {
        return Opacity(
          opacity: value,
          child: Transform.translate(
            offset: Offset(0, (1 - value) * 16),
            child: child,
          ),
        );
      },
      child: child,
    );
  }
}

/// Podium slots rise up + scale in with a slight bounce, staggered by rank
/// so #1 settles last for a small "drumroll" effect.
class _AnimatedPodiumSlot extends StatelessWidget {
  const _AnimatedPodiumSlot({required this.child, this.delay = Duration.zero});

  final Widget child;
  final Duration delay;

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: Duration(milliseconds: 600 + delay.inMilliseconds),
      curve: Curves.elasticOut,
      builder: (context, value, child) {
        final clamped = value.clamp(0.0, 1.0);
        return Opacity(
          opacity: clamped,
          child: Transform.scale(
            scale: 0.6 + (0.4 * clamped),
            child: child,
          ),
        );
      },
      child: child,
    );
  }
}
