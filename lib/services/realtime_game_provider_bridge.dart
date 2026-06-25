/// Real-Time Game Provider Enhancement
/// Adds proper real-time synchronization to GameProvider
/// 
/// Handles:
/// - Current bid amount updates (NOT showing 0)
/// - All bids for current player (latest bids list)
/// - Budget updates across devices
/// - Timer sync
/// - Table status updates
/// - Immediate UI updates

import 'dart:async';
import 'package:flutter/foundation.dart';

class RealtimeGameProviderBridge with ChangeNotifier {
  /// Current auction state
  int _currentBidAmount = 0;
  String _currentBidder = '';
  int _timerSeconds = 10;
  int _auctionPhase = 0;
  List<Map<String, dynamic>> _allBidsForPlayer = [];
  Map<String, dynamic> _playerBudgets = {};
  String _lastUpdateTime = '';
  
  // Getters
  int get currentBidAmount => _currentBidAmount;
  String get currentBidder => _currentBidder;
  int get timerSeconds => _timerSeconds;
  int get auctionPhase => _auctionPhase;
  List<Map<String, dynamic>> get allBidsForPlayer => _allBidsForPlayer;
  Map<String, dynamic> get playerBudgets => _playerBudgets;
  String get lastUpdateTime => _lastUpdateTime;
  
  Timer? _updateTimer;

  /// Initialize realtime bridge
  void initialize() {
    print('🔧 RealtimeGameProviderBridge initialized');
    _startPeriodicUpdates();
  }

  /// Update current bid amount from room
  void updateCurrentBid(int bidAmount, String bidderName) {
    if (_currentBidAmount != bidAmount || _currentBidder != bidderName) {
      print('💰 Bid updated: ₹${bidAmount}L from $bidderName (was ₹${_currentBidAmount}L)');
      _currentBidAmount = bidAmount;
      _currentBidder = bidderName;
      _updateTime();
      notifyListeners();
    }
  }

  /// Update timer
  void updateTimer(int seconds, int phase) {
    if (_timerSeconds != seconds || _auctionPhase != phase) {
      print('⏱️ Timer synced: ${seconds}s, phase=${phase}');
      _timerSeconds = seconds;
      _auctionPhase = phase;
      _updateTime();
      notifyListeners();
    }
  }

  /// Update bids for current player
  void updateBidsForPlayer(List<Map<String, dynamic>> bids) {
    if (bids.length != _allBidsForPlayer.length ||
        !_areBidsEqual(bids, _allBidsForPlayer)) {
      print('📋 Bids updated: ${bids.length} total for current player');
      _allBidsForPlayer = bids;
      _updateTime();
      notifyListeners();
    }
  }

  /// Update player budgets
  void updatePlayerBudgets(Map<String, dynamic> budgets) {
    if (budgets.toString() != _playerBudgets.toString()) {
      print('💵 Budgets updated: ${budgets.length} players');
      _playerBudgets = budgets;
      _updateTime();
      notifyListeners();
    }
  }

  /// Start periodic realtime checks
  void _startPeriodicUpdates() {
    _updateTimer?.cancel();
    _updateTimer = Timer.periodic(
      const Duration(milliseconds: 500), // Check every 500ms
      (_) {
        // This timer helps ensure UI stays in sync
        // Actual realtime updates come from Appwrite Realtime
        notifyListeners();
      },
    );
  }

  void _updateTime() {
    _lastUpdateTime = DateTime.now().toString();
  }

  bool _areBidsEqual(
    List<Map<String, dynamic>> a,
    List<Map<String, dynamic>> b,
  ) {
    if (a.length != b.length) return false;
    for (int i = 0; i < a.length; i++) {
      if (a[i]['bidAmount'] != b[i]['bidAmount'] ||
          a[i]['username'] != b[i]['username']) {
        return false;
      }
    }
    return true;
  }

  @override
  void dispose() {
    _updateTimer?.cancel();
    super.dispose();
  }
}
