import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ipl_auction_game/core/constants/app_constants.dart';
import 'package:ipl_auction_game/models/bid_model.dart';
import 'package:ipl_auction_game/models/player_model.dart';
import 'package:ipl_auction_game/models/room_model.dart';
import 'package:ipl_auction_game/models/room_player_model.dart';
import 'package:ipl_auction_game/providers/app_providers.dart';
import 'package:ipl_auction_game/providers/players_provider.dart';
import 'package:ipl_auction_game/providers/room_controller.dart';
import 'package:ipl_auction_game/providers/session_controller.dart';
import 'package:ipl_auction_game/screens/home_screen.dart';
import 'package:ipl_auction_game/screens/leaderboard_screen.dart';
import 'package:ipl_auction_game/screens/all_players_table_screen.dart';
import 'package:ipl_auction_game/screens/my_buys_screen.dart';
import 'package:ipl_auction_game/widgets/neon_button.dart';
import 'package:ipl_auction_game/widgets/player_image.dart';
import 'package:ipl_auction_game/widgets/shimmer_player_list.dart';

class AuctionScreen extends ConsumerStatefulWidget {
  const AuctionScreen({super.key});

  @override
  ConsumerState<AuctionScreen> createState() => _AuctionScreenState();
}

class _AuctionScreenState extends ConsumerState<AuctionScreen> {
  final _bidController = TextEditingController();
  int _currentIndex = 0;

  Timer? _countdownTimer;
  int _timeRemaining = 10;
  int _auctionPhase = 0;
  String _phaseText = 'Place your bids';
  // ✅ FIX: Prevents the auto-ticking timer and a manual Once/Twice/Sold/
  // Unsold button press from both trying to advance the phase at the same
  // moment, which could double-advance (e.g. skip straight from GOING ONCE
  // to GOING TWICE) and made the timer look like it was "partially working."
  bool _phaseTransitionInFlight = false;

  final List<Map<String, dynamic>> _lastFiveBids = [];
  bool _placingBid = false;
  final List<Map<String, dynamic>> _auctionResults = [];
  bool _redirectingHome = false;
  String? _lastBidsCacheKey;

  // ✅ FIX: Streams are created once in initState instead of on every build(),
  // which was creating new StreamSubscriptions on every frame and leaking them.
  Stream<List<RoomPlayerModel>>? _playersStream;
  Stream<List<Map<String, dynamic>>>? _bidsStream;
  String? _streamsForRoomId;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final room = ref.read(roomControllerProvider).value;
      if (room != null) {
        // Sync local state from whatever is already in the DB (e.g. screen
        // rebuilt mid-auction, or non-host just navigated here).
        _currentIndex = room.currentIplPlayerIndex;
        _timeRemaining = room.timer;
        _auctionPhase = room.auctionPhaseInt;
        _phaseText = _phaseTextForPhase(_auctionPhase, room.highestBid);
        _ensureStreams(room.roomId, room.roomCode);
      }

      if (ref.read(isHostProvider)) {
        _startTimerPhase();
      } else {
        // ✅ FIX: Non-hosts now also run a local countdown, seeded from the
        // DB's timer value, so their UI doesn't sit frozen.
        _tickTimer();
      }
    });
  }

  void _ensureStreams(String roomId, String roomCode) {
    if (_streamsForRoomId == roomId) return;
    _streamsForRoomId = roomId;

    _playersStream = ref.read(realtimeServiceProvider).subscribeToRoomPlayers(
      roomId,
      () => ref.read(databaseServiceProvider).getRoomPlayers(roomId),
      roomCode: roomCode,
    );

    _bidsStream = ref.read(realtimeServiceProvider).subscribeToBids(
      roomId,
      () async {
        final database = ref.read(databaseServiceProvider);
        final auction = await database.getAuctionForRoom(roomId);
        if (auction == null) return [];
        // ✅ FIX: Must match the key used when writing bids in
        // RoomController.placeBid (auction.roomId, not auction.id) — see
        // that function for why. Using a mismatched key here would mean
        // this query finds zero bids even though bids were recorded fine.
        final bids = await database.getBidsForAuction(auction.roomId);
        return bids.take(5).map((bid) {
          return {
            'id': bid.id,
            'bidderName': bid.username,
            'amount': bid.bidAmount,
            'timestamp': bid.timestamp ?? DateTime.now(),
            'playerName': bid.playerName,
          };
        }).toList();
      },
    );
  }

  @override
  void dispose() {
    _countdownTimer?.cancel();
    _bidController.dispose();
    _placingBid = false;
    super.dispose();
  }

  void _goHome() {
    if (_redirectingHome || !mounted) return;
    _redirectingHome = true;
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => const HomeScreen()),
      (route) => false,
    );
  }

  // ✅ FIX: Helper to translate phase int -> display text. Used both locally
  // and to sync from server state.
  String _phaseTextForPhase(int phase, int highestBid) {
    switch (phase) {
      case 1:
        return 'GOING ONCE';
      case 2:
        return 'GOING TWICE';
      case 3:
        return highestBid > 0 ? 'SOLD!' : 'UNSOLD';
      default:
        return 'Place your bids';
    }
  }

  void _startTimerPhase() {
    _countdownTimer?.cancel();
    setState(() {
      _timeRemaining = AppConstants.initialAuctionTimer;
      _auctionPhase = 0;
      _phaseText = 'Place your bids';
    });
    _tickTimer();
  }

  void _tickTimer() {
    // ✅ FIX: Cancel synchronously and immediately, before any other code
    // runs. Previously this same cancel happened, but callers like the
    // manual "Once"/"Twice" buttons did setState() and an `await` BEFORE
    // calling _tickTimer() again — leaving the old Timer.periodic free to
    // fire on its own schedule during that gap. If it fired in that window,
    // it could see the already-updated phase and call
    // _handlePhaseTransition() a second time concurrently with the button
    // press, double-advancing the phase (e.g. straight from GOING ONCE to
    // GOING TWICE) and making the timer look like it "skipped" or
    // "partially worked." Guarding with _phaseTransitionInFlight below
    // closes the remaining gap.
    _countdownTimer?.cancel();

    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }

      final room = ref.read(roomControllerProvider).value;
      if (room == null) return;

      final isHost = ref.read(isHostProvider);
      final nextTimer = (_timeRemaining - 1).clamp(0, 999999);

      setState(() {
        _timeRemaining = nextTimer;
      });

      // Only the host drives phase transitions and writes to the DB.
      // Non-hosts just count down locally and resync whenever a DB update
      // arrives (handled in the ref.listen block in build()).
      //
      // ✅ FIX: _phaseTransitionInFlight guard prevents this auto-tick from
      // calling _handlePhaseTransition() while a manual button press (or a
      // previous transition) is still in the middle of broadcasting to the
      // database. Without this, a fast double-fire could skip a phase.
      if (_timeRemaining <= 0 && isHost && !_phaseTransitionInFlight) {
        _handlePhaseTransition();
      }
    });
  }

  Future<void> _handlePhaseTransition() async {
    final isHost = ref.read(isHostProvider);
    if (!isHost || _phaseTransitionInFlight) return;

    _phaseTransitionInFlight = true;
    try {
      setState(() {
        if (_auctionPhase == 0) {
          _auctionPhase = 1;
          _timeRemaining = 3;
          _phaseText = 'GOING ONCE';
        } else if (_auctionPhase == 1) {
          _auctionPhase = 2;
          _timeRemaining = 3;
          _phaseText = 'GOING TWICE';
        } else if (_auctionPhase == 2) {
          _auctionPhase = 3;
          _phaseText = 'SOLD!';
          _countdownTimer?.cancel();
        }
      });

      if (_auctionPhase == 3) {
        await _broadcastPhaseChange('SOLD!', 0);
        Future.delayed(const Duration(seconds: 2), () => _handleAutoMove(true, null));
        return;
      }

      await _broadcastPhaseChange(_phaseText, _timeRemaining);
      _tickTimer();
    } finally {
      _phaseTransitionInFlight = false;
    }
  }

  Future<void> _broadcastPhaseChange(String phaseText, int timerValue) async {
    final room = ref.read(roomControllerProvider).value;
    if (room == null) return;
    try {
      await ref.read(databaseServiceProvider).updateRoomFields(room.roomId, {
        'timer': timerValue,
        'auctionPhase': _auctionPhase,
      });
    } catch (e) {
      print('⚠️ Phase broadcast failed: $e');
    }
  }

  void _handleAutoMove(bool sold, List<RoomPlayerModel>? roomPlayers) {
    final playersAsync = ref.read(playersProvider);
    playersAsync.whenData((players) {
      _moveToNextPlayer(players, roomPlayers, sold: sold);
    });
  }

  Future<void> _recordCurrentResult(PlayerModel player, RoomModel? room, List<RoomPlayerModel>? roomPlayers) async {
    if (room == null) return;

    // ✅ FIX: This entire function only records data for the post-auction
    // summary screen — it must never be able to block or crash the live
    // advance-to-next-player flow. Previously an unguarded exception here
    // (see the roomPlayers.first fix above) would silently abort the caller
    // (_moveToNextPlayer) before it ever reached the code that actually
    // moves to the next player, making Sold/Unsold look completely dead.
    try {
      final auction = await ref.read(databaseServiceProvider).getAuctionForRoom(room.roomId);
      if (auction == null) return;

      // ✅ FIX: Must use auction.roomId here, matching the key used when the
      // bid was originally written in RoomController.placeBid. This is the
      // exact lookup that decides "sold" vs "unsold" for the summary screen
      // and "My Bought Players" — using the wrong key meant it could never
      // find a real bid, so every player showed up as unsold regardless of
      // what actually happened during the live auction.
      final playerBids = await ref.read(databaseServiceProvider).getBidsForPlayer(auction.roomId, player.name);
      final hasBids = playerBids.isNotEmpty;

      final highestBid = hasBids ? playerBids.map((b) => b.bidAmount).reduce((a, b) => a > b ? a : b) : 0;
      final winnerBid = hasBids ? playerBids.first : null;
      final winnerName = winnerBid?.username ?? 'Unknown';

      final bidderTeam = hasBids && roomPlayers != null && roomPlayers.isNotEmpty
          ? (roomPlayers.firstWhere(
              (p) => p.username == winnerName,
              orElse: () => roomPlayers.first,
            ).teamName ?? 'TBD')
          : null;

      final isSold = hasBids;

      _auctionResults.removeWhere((entry) => entry['name'] == player.name);
      _auctionResults.add({
        'name': player.name,
        'role': player.role,
        'isForeign': player.isForeign,
        'basePrice': player.basePrice,
        'status': isSold ? 'sold' : 'unsold',
        'soldToTeam': isSold ? bidderTeam : null,
        'soldPrice': isSold ? highestBid : 0,
        'winnerName': isSold ? winnerName : null,
      });
    } catch (e) {
      // Summary data is best-effort. Log and move on — the live auction
      // must keep advancing regardless of what happens here.
      print('⚠️ _recordCurrentResult failed (non-fatal, auction continues): $e');
    }
  }

  // ✅ FIX: Root cause of "one device shows correct sold/unsold results,
  // other devices show everything as PENDING with 0 sold / 0 unsold."
  //
  // _auctionResults (used above) is only ever populated by
  // _recordCurrentResult, which is only ever called from _moveToNextPlayer
  // — and _moveToNextPlayer is ONLY ever called from the host-only
  // Sold/Unsold buttons and the host-only auto phase-transition timer.
  // Non-host devices never call _moveToNextPlayer at all, so their local
  // _auctionResults list stays permanently empty no matter what actually
  // happened in the live auction. The previous fixes made the underlying
  // bid records correct and reliable in the database — this function
  // finally makes the summary screens actually read from that source of
  // truth instead of each device's own incomplete local history.
  //
  // This does one network call per player that has already been auctioned
  // (determined by room.currentIplPlayerIndex — everything before that
  // index has been through the auction; everything at/after is still
  // pending). For a 100-player auction this is at most 100 calls, made
  // only when the user actually opens one of these summary screens, not
  // during live bidding — acceptable for a one-off summary view.
  Future<List<Map<String, dynamic>>> _fetchAuctionResultsFromDb(
    List<PlayerModel> players,
    RoomModel? room,
    List<RoomPlayerModel>? roomPlayers,
  ) async {
    if (room == null) return [];

    final db = ref.read(databaseServiceProvider);
    final auction = await db.getAuctionForRoom(room.roomId);
    if (auction == null) return [];

    // One call for ALL bids in this auction, then group locally by player —
    // far cheaper than one query per player.
    final allBids = await db.getBidsForAuction(auction.roomId);
    final bidsByPlayer = <String, List<BidModel>>{};
    for (final bid in allBids) {
      bidsByPlayer.putIfAbsent(bid.playerName, () => []).add(bid);
    }

    final processedCount = room.currentIplPlayerIndex.clamp(0, players.length);
    final results = <Map<String, dynamic>>[];

    for (var i = 0; i < processedCount; i++) {
      final player = players[i];
      final playerBids = bidsByPlayer[player.name] ?? const <BidModel>[];
      final hasBids = playerBids.isNotEmpty;

      // allBids is already ordered most-recent-first by getBidsForAuction;
      // since every bid must exceed the previous, the most recent bid for
      // a given player is also their highest/winning bid.
      final highestBid = hasBids
          ? playerBids.map((b) => b.bidAmount).reduce((a, b) => a > b ? a : b)
          : 0;
      final winnerName = hasBids ? playerBids.first.username : null;

      final bidderTeam = hasBids && roomPlayers != null && roomPlayers.isNotEmpty
          ? (roomPlayers.firstWhere(
              (p) => p.username == winnerName,
              orElse: () => roomPlayers.first,
            ).teamName ?? 'TBD')
          : null;

      results.add({
        'name': player.name,
        'role': player.role,
        'isForeign': player.isForeign,
        'basePrice': player.basePrice,
        'status': hasBids ? 'sold' : 'unsold',
        'soldToTeam': hasBids ? bidderTeam : null,
        'soldPrice': hasBids ? highestBid : 0,
        'winnerName': hasBids ? winnerName : null,
      });
    }

    return results;
  }

  Future<void> _placeBid(int amount, List<RoomPlayerModel>? roomPlayers) async {
    if (_placingBid) return;
    _placingBid = true;

    try {
      final room = ref.read(roomControllerProvider).value;
      if (room == null) {
        throw Exception('Room not loaded');
      }

      // ✅ FIX: Look up the actual IPL player's name from the players list
      // using _currentIndex, and pass it explicitly to placeBid(). The
      // previous version relied on RoomController.placeBid() reading
      // room.currentPlayer internally — but that field held a leftover
      // bidder-rotation userId from an earlier design, not the cricket
      // player's name, and it stopped updating after the first round. Every
      // bid recorded after round one was tagged with the wrong "player",
      // so getBidsForPlayer() in _recordCurrentResult could never find them
      // — making sold players silently show up as "unsold" in the summary.
      final playersAsyncValue = ref.read(playersProvider).value;
      final currentPlayerName = (playersAsyncValue != null && _currentIndex < playersAsyncValue.length)
          ? playersAsyncValue[_currentIndex].name
          : '';

      // ✅ FIX: This now goes through RoomController.placeBid, which writes
      // directly to the room document/bids collection rather than depending
      // on a possibly-broken Appwrite Function.
      final error = await ref.read(roomControllerProvider.notifier).placeBid(
            amount,
            playerName: currentPlayerName,
          );
      if (error != null) {
        throw Exception(error);
      }

      setState(() {
        _timeRemaining = AppConstants.initialAuctionTimer;
        _auctionPhase = 0;
        _phaseText = 'Place your bids';
      });

      _tickTimer();

      final session = ref.read(sessionControllerProvider);
      final bid = {
        'id': DateTime.now().millisecondsSinceEpoch.toString(),
        'bidderName': session.user?.username ?? 'Unknown',
        'teamCode': roomPlayers == null || roomPlayers.isEmpty
            ? 'TBD'
            : (roomPlayers.firstWhere(
                (player) => player.username == (session.user?.username ?? ''),
                orElse: () => roomPlayers.first,
              ).teamName ?? 'TBD'),
        'amount': amount,
        'timestamp': DateTime.now(),
      };

      setState(() {
        _lastFiveBids.insert(0, bid);
        if (_lastFiveBids.length > 5) _lastFiveBids.removeLast();
      });

      _bidController.clear();

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('✅ Bid placed for ₹${amount}L'),
            backgroundColor: Colors.green,
            duration: const Duration(seconds: 2),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Bid failed: $e'),
            backgroundColor: Colors.red,
            duration: const Duration(seconds: 3),
          ),
        );
      }
    } finally {
      _placingBid = false;
    }
  }

  // ✅ FIX: Only the host actually advances the room document (nextPlayer is
  // host-guarded inside RoomController now). Non-host clients get the new
  // currentIplPlayerIndex via the ref.listen sync in build() and update their
  // local _currentIndex from there — see _syncFromRoom.
  Future<void> _moveToNextPlayer(
    List<PlayerModel> players,
    List<RoomPlayerModel>? roomPlayers, {
    required bool sold,
  }) async {
    final room = ref.read(roomControllerProvider).value;
    final isHost = ref.read(isHostProvider);

    // ✅ FIX: Don't await this. It's purely best-effort data for the
    // post-auction summary screen (two sequential network calls), and
    // nothing in the advance-to-next-player path below depends on it
    // finishing first. Awaiting it here added real, noticeable latency to
    // every single Sold/Unsold press — on a slow connection this alone
    // could make the button feel unresponsive for several seconds even
    // before the StateError crash (now fixed) made it look fully dead.
    if (_currentIndex < players.length) {
      _recordCurrentResult(players[_currentIndex], room, roomPlayers);
    }

    if (!isHost) {
      // Non-hosts never drive this — they just wait for the DB update.
      return;
    }

    if (_currentIndex < players.length - 1) {
      try {
        if (room != null && mounted) {
          await ref.read(roomControllerProvider.notifier).nextPlayer(sold: sold);
        }
      } catch (e) {
        print('Error advancing player: $e');
      }

      setState(() {
        _currentIndex += 1;
        _lastFiveBids.clear();
      });
      _startTimerPhase();
      return;
    }

    try {
      if (mounted) {
        await ref.read(roomControllerProvider.notifier).updateRoomStatus(RoomStatus.completed);
        if (!context.mounted) return;
        Navigator.of(context).pushReplacement(
          MaterialPageRoute(builder: (_) => const LeaderboardScreen()),
        );
      }
    } catch (e) {
      print('Error completing auction: $e');
    }
  }

  void _handleSold(List<PlayerModel> players, List<RoomPlayerModel>? roomPlayers) async {
    if (_phaseTransitionInFlight) return;
    final room = ref.read(roomControllerProvider).value;
    if (room == null) return;

    _phaseTransitionInFlight = true;
    _countdownTimer?.cancel();
    setState(() {
      _phaseText = 'SOLD!';
      _auctionPhase = 3;
    });

    try {
      await ref.read(databaseServiceProvider).updateRoomFields(room.roomId, {
        'auctionPhase': 3,
        'timer': 0,
      });
    } catch (e) {
      print('⚠️ Failed to broadcast SOLD: $e');
    }

    Future.delayed(const Duration(seconds: 2), () {
      _phaseTransitionInFlight = false;
      _moveToNextPlayer(players, roomPlayers, sold: true);
    });
  }

  void _handleUnsold(List<PlayerModel> players, List<RoomPlayerModel>? roomPlayers) async {
    if (_phaseTransitionInFlight) return;
    final room = ref.read(roomControllerProvider).value;
    if (room == null) return;

    _phaseTransitionInFlight = true;
    _countdownTimer?.cancel();
    setState(() {
      _phaseText = 'UNSOLD';
      _auctionPhase = 3;
    });

    try {
      await ref.read(databaseServiceProvider).updateRoomFields(room.roomId, {
        'auctionPhase': 3,
        'timer': 0,
      });
    } catch (e) {
      print('⚠️ Failed to broadcast UNSOLD: $e');
    }

    Future.delayed(const Duration(seconds: 2), () {
      _phaseTransitionInFlight = false;
      _moveToNextPlayer(players, roomPlayers, sold: false);
    });
  }

  Widget _buildTopPlayerCard(PlayerModel? player, RoomModel? room) {
    final highest = room?.highestBid ?? 0;
    // ✅ FIX: Prefer the server-confirmed highestBidderName (set in DB by
    // RoomController.placeBid) over the local _lastFiveBids list, which can
    // lag behind on other clients due to stream timing.
    final highestBidder = (room?.highestBidderName?.isNotEmpty ?? false)
        ? room!.highestBidderName!
        : (_lastFiveBids.isNotEmpty
            ? _lastFiveBids.first['bidderName'] as String
            : 'No bids yet');

    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        gradient: LinearGradient(
          colors: [const Color(0xFF1E40AF), const Color(0xFF0C2D57)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        border: Border.all(color: Colors.amber.withOpacity(0.3), width: 2),
        boxShadow: [
          BoxShadow(
            color: Colors.amber.withOpacity(0.2),
            blurRadius: 20,
            spreadRadius: 0,
          ),
        ],
      ),
      padding: const EdgeInsets.all(20),
      child: Column(
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              PlayerImage(url: player?.imageUrl ?? '', size: 120),
              const SizedBox(width: 20),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      player?.name ?? 'No Player',
                      style: const TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.w900,
                        color: Colors.white,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(20),
                        color: Colors.amber.withOpacity(0.2),
                        border: Border.all(color: Colors.amber),
                      ),
                      child: Text(
                        player?.role ?? '',
                        style: const TextStyle(
                          color: Colors.amber,
                          fontWeight: FontWeight.w600,
                          fontSize: 12,
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'Country',
                                style: TextStyle(fontSize: 11, color: Colors.white70),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                player?.country ?? 'N/A',
                                style: const TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                  color: Colors.white,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(width: 16),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'Base Price',
                                style: TextStyle(fontSize: 11, color: Colors.white70),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                '₹${player?.basePrice ?? 0}L',
                                style: const TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                  color: Colors.lime,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          const Divider(color: Colors.white12),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: _buildBidInfoCard('Current Bid', '₹$highest L', Colors.amber),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _buildBidInfoCard('Bidder', highestBidder, Colors.white70),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildBidInfoCard(String label, String value, Color valueColor) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        color: Colors.white.withOpacity(0.05),
        border: Border.all(color: Colors.white10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: const TextStyle(fontSize: 11, color: Colors.white70)),
          const SizedBox(height: 6),
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 300),
            child: Text(
              value,
              key: ValueKey(value),
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w800,
                color: valueColor,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTimerSection(RoomModel? room, List<PlayerModel> players, List<RoomPlayerModel>? roomPlayers) {
    final isHost = ref.watch(isHostProvider);
    final sharedTimer = room?.timer ?? _timeRemaining;
    final color = _auctionPhase == 3 ? Colors.green : (_auctionPhase > 0 ? Colors.orange : Colors.amber);

    return Row(
      children: [
        Expanded(
          flex: 2,
          child: Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              gradient: LinearGradient(
                colors: [const Color(0xFF1F2937), const Color(0xFF111827)],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              border: Border.all(color: color.withOpacity(0.5), width: 2),
              boxShadow: [
                BoxShadow(color: color.withOpacity(0.2), blurRadius: 15),
              ],
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Auction Timer', style: TextStyle(color: Colors.white70, fontSize: 12)),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Icon(Icons.timer, color: color, size: 28),
                    const SizedBox(width: 12),
                    Text(
                      '$sharedTimer s',
                      style: TextStyle(
                        fontSize: 32,
                        fontWeight: FontWeight.w900,
                        color: color,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  _phaseText,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: color,
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(width: 12),
        if (isHost)
          Expanded(
            child: Column(
              children: [
                Wrap(spacing: 6, children: [
                  _buildHostButton('Once', () async {
                    if (_phaseTransitionInFlight) return;
                    // ✅ FIX: Cancel the running timer synchronously, before
                    // any setState or await, so it cannot fire mid-transition
                    // and race this button press.
                    _countdownTimer?.cancel();
                    _phaseTransitionInFlight = true;
                    setState(() {
                      _auctionPhase = 1;
                      _timeRemaining = 3;
                      _phaseText = 'GOING ONCE';
                    });
                    try {
                      await _broadcastPhaseChange('GOING ONCE', 3);
                    } finally {
                      _phaseTransitionInFlight = false;
                    }
                    _tickTimer();
                  }),
                  _buildHostButton('Twice', () async {
                    if (_phaseTransitionInFlight) return;
                    _countdownTimer?.cancel();
                    _phaseTransitionInFlight = true;
                    setState(() {
                      _auctionPhase = 2;
                      _timeRemaining = 3;
                      _phaseText = 'GOING TWICE';
                    });
                    try {
                      await _broadcastPhaseChange('GOING TWICE', 3);
                    } finally {
                      _phaseTransitionInFlight = false;
                    }
                    _tickTimer();
                  }),
                ]),
                const SizedBox(height: 8),
                Wrap(spacing: 6, children: [
                  _buildHostButton('✓ Sold', () => _handleSold(players, roomPlayers), success: true),
                  _buildHostButton('✗ Unsold', () => _handleUnsold(players, roomPlayers), warning: true),
                ]),
              ],
            ),
          ),
      ],
    );
  }

  Widget _buildHostButton(String label, VoidCallback onTap, {bool success = false, bool warning = false}) {
    return ActionChip(
      label: Text(label, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600)),
      backgroundColor: success
          ? Colors.green.withOpacity(0.2)
          : warning
              ? Colors.red.withOpacity(0.2)
              : Colors.blue.withOpacity(0.2),
      side: BorderSide(
        color: success
            ? Colors.green
            : warning
                ? Colors.red
                : Colors.blue,
      ),
      onPressed: onTap,
    );
  }

  Widget _buildBidControls(RoomModel? room, List<PlayerModel>? players, {List<RoomPlayerModel>? roomPlayers}) {
    final currentPlayer = players != null && _currentIndex < players.length ? players[_currentIndex] : null;
    final basePrice = currentPlayer?.basePrice ?? 0;
    final currentHighest = room?.highestBid ?? 0;
    final nextBid = currentHighest == 0 ? basePrice : currentHighest + 10;
    final isHost = ref.watch(isHostProvider);
    final roomHostMode = room?.hostMode;

    final canBid = !isHost || (roomHostMode == 'play');

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        gradient: LinearGradient(
          colors: [const Color(0xFF1F2937), const Color(0xFF111827)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        border: Border.all(color: Colors.white10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (canBid) ...[
            Container(
              margin: const EdgeInsets.only(bottom: 12),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(8),
                color: Colors.blue.withOpacity(0.1),
                border: Border.all(color: Colors.blue.withOpacity(0.3)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.info_outline, color: Colors.blue, size: 18),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _lastFiveBids.isEmpty
                          ? 'First bid starts at ₹$basePrice L (base price)'
                          : 'Minimum bid: ₹$nextBid L',
                      style: const TextStyle(fontSize: 12, color: Colors.blue),
                    ),
                  ),
                ],
              ),
            ),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _bidController,
                    keyboardType: TextInputType.number,
                    enabled: !_placingBid,
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
                    decoration: InputDecoration(
                      hintText: 'Enter bid (₹L)',
                      prefixText: '₹',
                      suffixText: 'L',
                      filled: true,
                      fillColor: Colors.white.withOpacity(0.05),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: const BorderSide(color: Colors.white10),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                NeonButton(
                  label: _placingBid ? 'Bidding...' : 'Bid',
                  icon: Icons.gavel,
                  onTap: _placingBid
                      ? null
                      : () async {
                          final bidAmount = _bidController.text.trim().isEmpty
                              ? nextBid
                              : int.tryParse(_bidController.text.trim()) ?? nextBid;
                          if (bidAmount < nextBid) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(content: Text('Bid must be at least ₹$nextBid L'), backgroundColor: Colors.red),
                            );
                            return;
                          }
                          await _placeBid(bidAmount, roomPlayers);
                        },
                ),
              ],
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (_lastFiveBids.isEmpty)
                  _buildPresetBidButton('Base (₹$basePrice L)', basePrice, roomPlayers)
                else
                  _buildPresetBidButton('Bid ₹$nextBid L', nextBid, roomPlayers),
                _buildPresetBidButton('+50L', (room?.highestBid ?? 0) + 50, roomPlayers),
                _buildPresetBidButton('+100L', (room?.highestBid ?? 0) + 100, roomPlayers),
              ],
            ),
          ] else
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                color: Colors.blue.withOpacity(0.1),
                border: Border.all(color: Colors.blue.withOpacity(0.3)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.admin_panel_settings, color: Colors.blue),
                  const SizedBox(width: 12),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Conducting Mode',
                          style: TextStyle(
                            color: Colors.blue,
                            fontWeight: FontWeight.w700,
                            fontSize: 14,
                          ),
                        ),
                        SizedBox(height: 4),
                        Text(
                          'You are conducting only • Cannot bid',
                          style: TextStyle(color: Colors.blue, fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildPresetBidButton(String label, int amount, List<RoomPlayerModel>? roomPlayers) {
    return ActionChip(
      label: Text(label, style: const TextStyle(fontWeight: FontWeight.w600)),
      backgroundColor: Colors.amber.withOpacity(0.2),
      side: const BorderSide(color: Colors.amber),
      onPressed: _placingBid ? null : () => _placeBid(amount, roomPlayers),
    );
  }

  Widget _buildLastFiveBids() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        gradient: LinearGradient(
          colors: [const Color(0xFF1F2937), const Color(0xFF111827)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        border: Border.all(color: Colors.white10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.trending_up, color: Colors.amber, size: 20),
              const SizedBox(width: 8),
              const Text(
                'Latest Bids',
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: Colors.white),
              ),
              const Spacer(),
              Text(
                '${_lastFiveBids.length}/5',
                style: const TextStyle(fontSize: 12, color: Colors.white70),
              ),
            ],
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: 140,
            child: _lastFiveBids.isEmpty
                ? Center(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const Icon(Icons.hourglass_empty, color: Colors.white30, size: 32),
                        const SizedBox(height: 8),
                        const Text('No bids yet', style: TextStyle(color: Colors.white70, fontSize: 12)),
                      ],
                    ),
                  )
                : ListView.separated(
                    itemCount: _lastFiveBids.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 8),
                    itemBuilder: (context, i) {
                      final bid = _lastFiveBids[i];
                      return AnimatedContainer(
                        duration: const Duration(milliseconds: 300),
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(10),
                          color: i == 0
                              ? Colors.amber.withOpacity(0.15)
                              : Colors.white.withOpacity(0.05),
                          border: Border.all(
                            color: i == 0 ? Colors.amber.withOpacity(0.5) : Colors.white10,
                          ),
                        ),
                        child: Row(
                          children: [
                            CircleAvatar(
                              radius: 18,
                              backgroundColor: Colors.amber.withOpacity(0.2),
                              child: Text(
                                (bid['teamCode'] as String?)?.isNotEmpty == true
                                    ? (bid['teamCode'] as String)[0]
                                    : (bid['bidderName'] as String).isNotEmpty
                                        ? (bid['bidderName'] as String)[0]
                                        : '?',
                                style: const TextStyle(fontWeight: FontWeight.w700, color: Colors.amber),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    bid['bidderName'] as String,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w600,
                                      fontSize: 13,
                                      color: Colors.white,
                                    ),
                                  ),
                                  Text(
                                    bid['teamCode'] as String? ?? '',
                                    style: const TextStyle(fontSize: 11, color: Colors.white70),
                                  ),
                                ],
                              ),
                            ),
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                Text(
                                  '₹${bid['amount']}L',
                                  style: const TextStyle(
                                    color: Colors.lime,
                                    fontWeight: FontWeight.w900,
                                    fontSize: 14,
                                  ),
                                ),
                                const Text(
                                  'bid',
                                  style: TextStyle(fontSize: 10, color: Colors.white70),
                                ),
                              ],
                            ),
                          ],
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildMyStats(RoomModel? room, List<RoomPlayerModel>? roomPlayers) {
    final uid = ref.read(sessionControllerProvider).uid;

    if (uid == null || roomPlayers == null || roomPlayers.isEmpty) {
      return const SizedBox.shrink();
    }

    final myPlayer = roomPlayers.firstWhere((p) => p.userId == uid, orElse: () => roomPlayers.first);

    // ✅ FIX: Previously this used `_playerBidTotal`, a local counter that
    // added the FULL amount of every single bid the player placed —
    // including bids on players they were later outbid on and never won.
    // Bidding ₹50L, getting outbid, and the player selling to someone else
    // for ₹80L still counted as ₹50L "spent" for you, even though you paid
    // nothing and own nothing. On top of that, it was double-counted: this
    // screen subtracted _playerBidTotal from myPlayer.budget, but budget
    // already reflects real deductions from actual wins (see
    // RoomController.deductBudget, called only when a player is actually
    // sold to someone) — so a real win would get subtracted twice.
    //
    // myPlayer.budget alone is already the correct "purse remaining": it
    // starts at 1000 and only ever decreases when this player actually wins
    // an auction round. "Spent" is simply the inverse of that.
    const startingPurse = 1000;
    final purseRemaining = myPlayer.budget;
    final myTotalSpent = (startingPurse - myPlayer.budget).clamp(0, startingPurse);

    return Row(
      children: [
        Expanded(
          child: Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              gradient: LinearGradient(
                colors: [const Color(0xFF10B981), const Color(0xFF059669)],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Purse Remaining', style: TextStyle(fontSize: 11, color: Colors.white70)),
                const SizedBox(height: 6),
                Text(
                  '₹$purseRemaining L',
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900, color: Colors.white),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              gradient: LinearGradient(
                colors: [const Color(0xFFEF4444), const Color(0xFFDC2626)],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Spent', style: TextStyle(fontSize: 11, color: Colors.white70)),
                const SizedBox(height: 6),
                Text(
                  '₹$myTotalSpent L',
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900, color: Colors.white),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final roomAsync = ref.watch(roomControllerProvider);
    final playersAsync = ref.watch(playersProvider);

    final room = roomAsync.value;
    if (room != null) {
      _ensureStreams(room.roomId, room.roomCode);
    }

    // ✅ FIX: Comprehensive sync block. Non-host clients now mirror:
    //  - auctionPhase / phase text
    //  - timer value (restarts local countdown from server value)
    //  - currentIplPlayerIndex -> local _currentIndex (advances player card)
    //  - highestBid/highestBidder are read directly from `room` in the
    //    builders above, so no separate sync needed for those.
    ref.listen(roomControllerProvider, (previous, next) {
      if (previous?.value != null && next.value == null) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _goHome());
        return;
      }
      if (previous?.value == null || next.value == null) return;

      final prevRoom = previous!.value!;
      final nextRoom = next.value!;
      final isHost = ref.read(isHostProvider);

      if (isHost) {
        // Host drives state locally; no need to pull from DB.
        return;
      }

      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;

        var shouldSetState = false;
        final updates = <VoidCallback>[];

        if (prevRoom.timer != nextRoom.timer) {
          updates.add(() => _timeRemaining = nextRoom.timer);
          shouldSetState = true;
        }
        if (prevRoom.auctionPhaseInt != nextRoom.auctionPhaseInt) {
          updates.add(() {
            _auctionPhase = nextRoom.auctionPhaseInt;
            _phaseText = _phaseTextForPhase(_auctionPhase, nextRoom.highestBid);
          });
          shouldSetState = true;
        }
        if (prevRoom.currentIplPlayerIndex != nextRoom.currentIplPlayerIndex) {
          updates.add(() {
            _currentIndex = nextRoom.currentIplPlayerIndex;
            _lastFiveBids.clear();
          });
          shouldSetState = true;
        }

        if (shouldSetState) {
          setState(() {
            for (final update in updates) {
              update();
            }
          });
          // ✅ FIX: Previously this unconditionally called _tickTimer(),
          // which cancels and restarts the underlying Timer.periodic from
          // scratch. That seems harmless, but room.timer in the database
          // resets to 8 on EVERY bid (see RoomController.placeBid) — not
          // just on phase transitions. During active bidding, this block
          // could fire several times within the same 8-second window, each
          // time tearing down and recreating the countdown timer. The
          // *displayed* number was still correct each time, but the
          // countdown effectively never got more than a second of
          // uninterrupted ticking before being reset again — looking
          // exactly like "stuck at 8" to anyone watching, even though the
          // underlying value was technically accurate at every moment.
          //
          // Fixed: only call _tickTimer() (which recreates the periodic
          // timer) when there ISN'T already one running. If a timer is
          // already active, just let it keep ticking — the _timeRemaining
          // value was already updated above via setState, so the running
          // timer's next tick will simply continue counting down from the
          // freshly-synced number instead of restarting the whole cycle.
          if (_auctionPhase < 3 && (_countdownTimer == null || !_countdownTimer!.isActive)) {
            _tickTimer();
          }
        }
      });
    });

    return Scaffold(
      appBar: AppBar(
        title: const Text('🎯 Live Auction'),
        elevation: 0,
        backgroundColor: const Color(0xFF0F172A),
        actions: [
          Padding(
            padding: const EdgeInsets.all(8.0),
            child: Center(
              child: Chip(
                label: Text('${_currentIndex + 1}/${playersAsync.value?.length ?? 0}'),
                avatar: const Icon(Icons.sports_cricket, size: 18),
              ),
            ),
          ),
        ],
      ),
      body: playersAsync.when(
        data: (players) {
          return roomAsync.when(
            data: (room) {
              if (room == null) {
                return const Center(child: Text('Room missing'));
              }

              if (_currentIndex >= players.length) {
                return Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        padding: const EdgeInsets.all(24),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(16),
                          gradient: const LinearGradient(
                            colors: [Color(0xFF10B981), Color(0xFF059669)],
                          ),
                        ),
                        child: const Column(
                          children: [
                            Icon(Icons.check_circle, size: 64, color: Colors.white),
                            SizedBox(height: 16),
                            Text(
                              'Auction Complete!',
                              style: TextStyle(
                                fontSize: 24,
                                fontWeight: FontWeight.w900,
                                color: Colors.white,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 24),
                      FilledButton.icon(
                        onPressed: () async {
                          await ref.read(roomControllerProvider.notifier).updateRoomStatus(RoomStatus.completed);
                          if (!context.mounted) return;
                          Navigator.of(context).pushReplacement(
                            MaterialPageRoute(builder: (_) => const LeaderboardScreen()),
                          );
                        },
                        icon: const Icon(Icons.emoji_events),
                        label: const Text('View Final Summary'),
                      ),
                    ],
                  ),
                );
              }

              final currentPlayer = players[_currentIndex];

              return StreamBuilder<List<RoomPlayerModel>>(
                stream: _playersStream,
                builder: (context, snapshot) {
                  final roomPlayers = snapshot.data;
                  final sessionUser = ref.read(sessionControllerProvider).user?.username ?? '';

                  return StreamBuilder<List<Map<String, dynamic>>>(
                    stream: _bidsStream,
                    builder: (context, bidsSnapshot) {
                      if (bidsSnapshot.hasData && bidsSnapshot.data != null) {
                        final newBids = bidsSnapshot.data!;
                        if (newBids.isNotEmpty) {
                          final cacheKey = newBids
                              .map((b) => '${b['id']}:${b['amount']}')
                              .join('|');

                          if (cacheKey != _lastBidsCacheKey) {
                            final enrichedBids = newBids.map((bid) {
                              String teamCode = 'TBD';
                              if (roomPlayers != null && roomPlayers.isNotEmpty) {
                                final bidder = roomPlayers.firstWhere(
                                  (p) => p.username == bid['bidderName'],
                                  orElse: () => roomPlayers.first,
                                );
                                teamCode = bidder.teamName ?? 'TBD';
                              }
                              return {
                                ...bid,
                                'teamCode': teamCode,
                              };
                            }).toList();

                            WidgetsBinding.instance.addPostFrameCallback((_) {
                              if (mounted) {
                                setState(() {
                                  _lastBidsCacheKey = cacheKey;
                                  _lastFiveBids.clear();
                                  _lastFiveBids.addAll(enrichedBids);
                                });
                              }
                            });
                          }
                        }
                      }

                      return SingleChildScrollView(
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              _buildTopPlayerCard(currentPlayer, room),
                              const SizedBox(height: 16),
                              _buildTimerSection(room, players, roomPlayers),
                              const SizedBox(height: 16),
                              _buildBidControls(room, players, roomPlayers: roomPlayers),
                              const SizedBox(height: 16),
                              _buildMyStats(room, roomPlayers),
                              const SizedBox(height: 16),
                              _buildLastFiveBids(),
                              const SizedBox(height: 16),
                              Row(
                                children: [
                                  Expanded(
                                    child: FilledButton.icon(
                                      onPressed: () async {
                                        // ✅ FIX: Fetch real results from the
                                        // database instead of using the local
                                        // _auctionResults list, which is empty
                                        // on every non-host device. See
                                        // _fetchAuctionResultsFromDb for the
                                        // full explanation.
                                        showDialog(
                                          context: context,
                                          barrierDismissible: false,
                                          builder: (_) => const Center(child: CircularProgressIndicator()),
                                        );
                                        final results = await _fetchAuctionResultsFromDb(players, room, roomPlayers);
                                        if (!context.mounted) return;
                                        Navigator.of(context).pop(); // close loading dialog
                                        Navigator.of(context).push(
                                          MaterialPageRoute(
                                            builder: (_) => AllPlayersTableScreen(
                                              players: players,
                                              auctionResults: results,
                                            ),
                                          ),
                                        );
                                      },
                                      icon: const Icon(Icons.table_view),
                                      label: const Text('All Players Table'),
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: FilledButton.icon(
                                      onPressed: () async {
                                        // ✅ FIX: Same as above — fetch real
                                        // results from the database so this
                                        // shows the player's actual won
                                        // players regardless of which device
                                        // drove the live auction.
                                        showDialog(
                                          context: context,
                                          barrierDismissible: false,
                                          builder: (_) => const Center(child: CircularProgressIndicator()),
                                        );
                                        final results = await _fetchAuctionResultsFromDb(players, room, roomPlayers);
                                        if (!context.mounted) return;
                                        Navigator.of(context).pop(); // close loading dialog
                                        Navigator.of(context).push(
                                          MaterialPageRoute(
                                            builder: (_) => MyBuysScreen(
                                              players: results
                                                  .where((entry) => entry['status'] == 'sold' && entry['winnerName'] == sessionUser)
                                                  .toList(),
                                              teamName: () {
                                                if (roomPlayers == null || roomPlayers.isEmpty) {
                                                  return '';
                                                }
                                                final matchingPlayers = roomPlayers.where((player) => player.username == sessionUser).toList();
                                                return (matchingPlayers.isNotEmpty ? matchingPlayers.first.teamName : roomPlayers.first.teamName) ?? '';
                                              }(),
                                            ),
                                          ),
                                        );
                                      },
                                      icon: const Icon(Icons.shopping_bag),
                                      label: const Text('My Bought Players'),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 16),
                              Container(
                                padding: const EdgeInsets.all(16),
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(12),
                                  gradient: LinearGradient(
                                    colors: [const Color(0xFF1F2937), const Color(0xFF111827)],
                                    begin: Alignment.topLeft,
                                    end: Alignment.bottomRight,
                                  ),
                                  border: Border.all(color: Colors.white10),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Row(
                                      children: [
                                        Icon(Icons.list, color: Colors.amber, size: 20),
                                        SizedBox(width: 8),
                                        Text(
                                          'Players Queue',
                                          style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 12),
                                    SizedBox(
                                      height: 200,
                                      child: ListView.separated(
                                        itemBuilder: (_, index) {
                                          final p = players[index];
                                          final isCurrent = index == _currentIndex;
                                          final isProcessed = index < _currentIndex;
                                          return Container(
                                            padding: const EdgeInsets.all(10),
                                            decoration: BoxDecoration(
                                              borderRadius: BorderRadius.circular(10),
                                              color: isCurrent
                                                  ? Colors.amber.withOpacity(0.15)
                                                  : isProcessed
                                                      ? Colors.green.withOpacity(0.1)
                                                      : Colors.white.withOpacity(0.03),
                                              border: Border.all(
                                                color: isCurrent
                                                    ? Colors.amber.withOpacity(0.5)
                                                    : Colors.white10,
                                              ),
                                            ),
                                            child: Row(
                                              children: [
                                                CircleAvatar(
                                                  backgroundColor: isCurrent
                                                      ? Colors.amber
                                                      : isProcessed
                                                          ? Colors.green
                                                          : Colors.white10,
                                                  child: Text(
                                                    '${index + 1}',
                                                    style: TextStyle(
                                                      fontWeight: FontWeight.w700,
                                                      color: isCurrent || isProcessed ? Colors.white : Colors.white30,
                                                    ),
                                                  ),
                                                ),
                                                const SizedBox(width: 12),
                                                Expanded(
                                                  child: Column(
                                                    crossAxisAlignment: CrossAxisAlignment.start,
                                                    children: [
                                                      Text(
                                                        p.name,
                                                        style: TextStyle(
                                                          fontWeight: FontWeight.w600,
                                                          fontSize: 13,
                                                          color: isCurrent ? Colors.amber : Colors.white,
                                                        ),
                                                      ),
                                                      Text(
                                                        '${p.role} • ₹${p.basePrice}L',
                                                        style: const TextStyle(fontSize: 11, color: Colors.white70),
                                                      ),
                                                    ],
                                                  ),
                                                ),
                                                if (isCurrent)
                                                  const Icon(Icons.play_arrow, color: Colors.amber)
                                                else if (isProcessed)
                                                  const Icon(Icons.check_circle, color: Colors.green, size: 18),
                                              ],
                                            ),
                                          );
                                        },
                                        separatorBuilder: (_, __) => const SizedBox(height: 8),
                                        itemCount: players.length,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 20),
                            ],
                          ),
                        ),
                      );
                    },
                  );
                },
              );
            },
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (e, _) => Center(child: Text(e.toString())),
          );
        },
        loading: () => const ShimmerPlayerList(),
        error: (e, _) => Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('Failed to load players: $e'),
              TextButton(
                onPressed: () => ref.refresh(playersProvider),
                child: const Text('Retry'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}