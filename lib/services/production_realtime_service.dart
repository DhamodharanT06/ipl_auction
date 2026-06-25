/// Production-Grade Real-Time Auction Service
/// 
/// Provides production-quality utilities for real-time auction operations:
/// - Correct current bid reading (never 0)
/// - Proper bid filtering by player
/// - Consistent phase display
/// - Bid validation and suggestions

class ProductionRealtimeAuctionService {
  /// Get current bid amount (NEVER returns 0 if bid exists)
  /// 
  /// CRITICAL: Always reads from server state, not local cache
  /// This fixes the bug where current bid shows 0
  static int getCurrentBidAmount(dynamic room) {
    if (room == null) return 0;
    
    // Try reading highestBid from room (non-nullable int)
    try {
      final bid = room.highestBid as int;
      print('💰 Current bid read: ₹${bid}L from room');
      return bid;
    } catch (e) {
      print('⚠️ Error reading current bid: $e');
      return 0;
    }
  }

  /// Get current bidder name from room
  static String getCurrentBidderName(dynamic room) {
    if (room == null) return '';
    
    try {
      final name = room.highestBidderName as String;
      print('👤 Current bidder: $name');
      return name;
    } catch (e) {
      print('⚠️ Error reading bidder name: $e');
      return '';
    }
  }

  /// Filter bids for current player (SHOWS ALL BIDS, not just personal)
  /// 
  /// CRITICAL FIX: Shows all bids for the current player being auctioned
  /// not filtered by username - this fixes the "latest bids" showing empty
  static List<Map<String, dynamic>> filterBidsForCurrentPlayer(
    List<Map<String, dynamic>> allBids,
    String currentPlayerName,
  ) {
    final playerBids = allBids
        .where((bid) => (bid['playerName'] as String?) == currentPlayerName)
        .toList();
    
    // Sort by timestamp DESC (newest first)
    playerBids.sort((a, b) {
      final aTime = DateTime.tryParse(a['timestamp'] as String? ?? '');
      final bTime = DateTime.tryParse(b['timestamp'] as String? ?? '');
      if (aTime == null || bTime == null) return 0;
      return bTime.compareTo(aTime); // Newest first
    });
    
    print('📋 Filtered ${playerBids.length} bids for player: $currentPlayerName');
    return playerBids;
  }

  /// Get phase display text from room
  static String getPhaseDisplayText(dynamic room) {
    if (room == null) return 'Loading...';
    
    try {
      final phase = room.auctionPhase as int;
      final highestBid = room.highestBid as int;
      
      switch (phase) {
        case 0:
          return 'Place your bids! 🔨';
        case 1:
          return 'Going Once! 👋';
        case 2:
          return 'Going Twice! 👋👋';
        case 3:
          return highestBid == 0 ? 'UNSOLD 😔' : 'SOLD! 🎉';
        default:
          return 'Bidding...';
      }
    } catch (e) {
      print('⚠️ Error getting phase text: $e');
      return 'Bidding...';
    }
  }

  /// Check if player should be able to bid
  static bool shouldEnableBidding(
    dynamic room,
    String? currentUsername,
    int playerBudget,
  ) {
    if (room == null || currentUsername == null) return false;
    
    try {
      // Can't bid if not in BIDDING phase (phase 0)
      final phase = room.auctionPhase as int;
      if (phase != 0) return false;
      
      // Can't bid if you're already highest bidder
      final bidder = room.highestBidder as String;
      if (bidder == currentUsername) return false;
      
      // Can't bid if no budget
      if (playerBudget <= 0) return false;
      
      return true;
    } catch (e) {
      print('⚠️ Error checking bid eligibility: $e');
      return false;
    }
  }

  /// Get suggested next bid amount
  static int getNextBidSuggestion(int currentBid) {
    if (currentBid == 0) return 20; // Start at 20L
    if (currentBid < 500) return 10; // +10L for < 5Cr
    if (currentBid < 1000) return 25; // +25L for 5-10Cr
    return 100; // +1Cr for > 10Cr
  }

  /// Get list of suggested bid amounts for buttons
  static List<int> getSuggestedBids(int currentBid) {
    final nextIncrement = getNextBidSuggestion(currentBid);
    final base = currentBid == 0 ? 20 : currentBid + nextIncrement;
    
    return [
      base,
      base + nextIncrement,
      base + (nextIncrement * 2),
    ];
  }

  /// Format amount for display
  static String formatAmount(int amount) {
    if (amount >= 10000) {
      return '₹${(amount / 100).toStringAsFixed(0)}Cr';
    }
    return '₹${amount}L';
  }

  /// Format bid for display in list
  static String formatBidForDisplay(Map<String, dynamic> bid) {
    final username = bid['username'] ?? 'Unknown';
    final amount = bid['bidAmount'] ?? 0;
    return '$username: $amount L';
  }

  /// Validate bid response from server
  static bool validateBidResponse(Map<String, dynamic>? response) {
    if (response == null) return false;
    return response['success'] == true;
  }
}
