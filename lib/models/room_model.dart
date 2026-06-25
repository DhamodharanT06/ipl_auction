enum RoomStatus { waiting, inAuction, completed }

class RoomModel {
  const RoomModel({
    required this.roomId,
    required this.roomCode,
    required this.hostId,
    required this.hostName,
    this.status = RoomStatus.waiting,
    this.playerCount = 0,
    this.maxPlayers = 8,
    this.createdAt,
    this.participants = const [],
    this.currentPlayer,
    this.currentOrder = const [],
    this.highestBid = 0,
    // ✅ FIX: Added highestBidder (userId) and highestBidderName (display name)
    this.highestBidder,
    this.highestBidderName,
    this.auctionState,
    // ✅ FIX: auctionPhaseInt stores the integer phase (0-3) from DB field 'auctionPhase'
    this.auctionPhaseInt = 0,
    this.timer = 0,
    this.hostMode,
    this.allReadyForResult = false,
    // ✅ FIX: currentIplPlayerIndex tracks which IPL player card to show on all clients
    this.currentIplPlayerIndex = 0,
    this.updatedAt,
  });

  final String roomId;
  final String roomCode;
  final String hostId;
  final String hostName;
  final RoomStatus status;
  final int playerCount;
  final int maxPlayers;
  final DateTime? createdAt;
  final List participants;
  final String? currentPlayer;
  final List<String> currentOrder;
  final int highestBid;
  final String? highestBidder;      // userId of highest bidder
  final String? highestBidderName;  // display name of highest bidder
  final dynamic auctionState;
  final int auctionPhaseInt;        // 0=bidding, 1=once, 2=twice, 3=sold/unsold
  final int timer;
  final String? hostMode;
  final bool allReadyForResult;
  final int currentIplPlayerIndex;  // which IPL player (from playersProvider) is on the block
  final DateTime? updatedAt;

  factory RoomModel.fromMap(Map<String, dynamic> map) {
    return RoomModel(
      roomId: map['\$id'] as String? ?? map['roomId'] as String? ?? '',
      roomCode: (map['roomCode'] ?? '') as String,
      hostId: (map['hostId'] ?? '') as String,
      hostName: (map['hostName'] ?? 'Host') as String,
      status: _statusFromString((map['status'] ?? 'waiting') as String),
      playerCount: ((map['playerCount'] ?? 0) as num).toInt(),
      maxPlayers: ((map['maxPlayers'] ?? 8) as num).toInt(),
      createdAt: map['\$createdAt'] != null
          ? DateTime.tryParse(map['\$createdAt'].toString())
          : (map['createdAt'] != null
              ? DateTime.tryParse(map['createdAt'].toString())
              : null),
      participants: map['participants'] ?? [],
      currentPlayer: map['currentPlayer'] as String?,
      currentOrder: List<String>.from(map['currentOrder'] ?? []),
      highestBid: ((map['highestBid'] ?? 0) as num).toInt(),
      highestBidder: map['highestBidder'] as String?,
      highestBidderName: map['highestBidderName'] as String?,
      auctionState: map['auctionState'] ?? map['auction_state'],
      auctionPhaseInt: ((map['auctionPhase'] ?? 0) as num).toInt(),
      timer: ((map['timer'] ?? 0) as num).toInt(),
      hostMode: map['hostMode'] as String?,
      allReadyForResult: (map['allReadyForResult'] ?? false) as bool,
      currentIplPlayerIndex:
          ((map['currentIplPlayerIndex'] ?? 0) as num).toInt(),
      updatedAt: map['\$updatedAt'] != null
          ? DateTime.tryParse(map['\$updatedAt'].toString())
          : (map['updatedAt'] != null
              ? DateTime.tryParse(map['updatedAt'].toString())
              : null),
    );
  }

  // ✅ FIX: toMap() only writes core fields. Auction fields are always updated
  // via updateRoomFields() to avoid overwriting timer/highestBid/etc.
  Map<String, dynamic> toMap() {
    return {
      'roomCode': roomCode,
      'hostId': hostId,
      'hostName': hostName,
      'status': _statusToString(status),
      'playerCount': playerCount,
      'maxPlayers': maxPlayers,
    };
  }

  // ✅ FIX: copyWith uses _unset sentinel so nullable fields can be cleared.
  static const _unset = Object();

  RoomModel copyWith({
    String? roomCode,
    String? hostId,
    String? hostName,
    RoomStatus? status,
    int? playerCount,
    int? maxPlayers,
    DateTime? createdAt,
    List? participants,
    String? currentPlayer,
    List<String>? currentOrder,
    int? highestBid,
    Object? highestBidder = _unset,
    Object? highestBidderName = _unset,
    dynamic auctionState,
    int? auctionPhaseInt,
    int? timer,
    String? hostMode,
    bool? allReadyForResult,
    int? currentIplPlayerIndex,
    DateTime? updatedAt,
  }) {
    return RoomModel(
      roomId: roomId,
      roomCode: roomCode ?? this.roomCode,
      hostId: hostId ?? this.hostId,
      hostName: hostName ?? this.hostName,
      status: status ?? this.status,
      playerCount: playerCount ?? this.playerCount,
      maxPlayers: maxPlayers ?? this.maxPlayers,
      createdAt: createdAt ?? this.createdAt,
      participants: participants ?? this.participants,
      currentPlayer: currentPlayer ?? this.currentPlayer,
      currentOrder: currentOrder ?? this.currentOrder,
      highestBid: highestBid ?? this.highestBid,
      highestBidder: highestBidder == _unset
          ? this.highestBidder
          : highestBidder as String?,
      highestBidderName: highestBidderName == _unset
          ? this.highestBidderName
          : highestBidderName as String?,
      auctionState: auctionState ?? this.auctionState,
      auctionPhaseInt: auctionPhaseInt ?? this.auctionPhaseInt,
      timer: timer ?? this.timer,
      hostMode: hostMode ?? this.hostMode,
      allReadyForResult: allReadyForResult ?? this.allReadyForResult,
      currentIplPlayerIndex:
          currentIplPlayerIndex ?? this.currentIplPlayerIndex,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  static RoomStatus _statusFromString(String value) {
    switch (value) {
      case 'waiting':
        return RoomStatus.waiting;
      case 'in_auction':
      case 'active':
        return RoomStatus.inAuction;
      case 'completed':
        return RoomStatus.completed;
      case 'selection':
        return RoomStatus.waiting;
      default:
        return RoomStatus.waiting;
    }
  }

  static String _statusToString(RoomStatus status) {
    switch (status) {
      case RoomStatus.waiting:
        return 'waiting';
      case RoomStatus.inAuction:
        return 'in_auction';
      case RoomStatus.completed:
        return 'completed';
    }
  }
}