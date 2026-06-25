import 'dart:convert';

import 'package:appwrite/appwrite.dart';
import 'package:appwrite/models.dart' as models;
import 'package:ipl_auction_game/core/config/appwrite_env.dart';

class FunctionService {
  FunctionService(this._functions);

  final Functions _functions;

  /// Place a bid with server-side validation
  /// Returns the server response including bidId and highestBid
  Future<Map<String, dynamic>> placeBid({
    required String roomId,
    required int bidAmount,
    required String userId,
    required String username,
    required String playerName,
    required String auctionId,
  }) async {
    try {
      print('📤 [FunctionService] Calling bid function: ${AppwriteEnv.bidFunctionId}');
      print('   roomId=$roomId, bidAmount=$bidAmount, userId=$userId, username=$username');
      
      final response = await _functions.createExecution(
        functionId: AppwriteEnv.bidFunctionId,
        body: jsonEncode({
          'roomId': roomId,
          'bidAmount': bidAmount,
          'userId': userId,
          'username': username,
          'playerName': playerName,
          'auctionId': auctionId,
        }),
      );

      print('📥 [FunctionService] Bid response status: ${response.status}');
      print('   Response body: ${response.responseBody}');
      
      final decoded = _decodeResponse(response);
      print('   Decoded: $decoded');
      
      if (decoded['success'] != true) {
        final message = decoded['message'] ?? decoded['error'] ?? 'Bid failed for unknown reason';
        throw Exception(message);
      }
      
      return decoded;
    } catch (e, st) {
      print('❌ [FunctionService] Bid function error: $e');
      print('   Stack: $st');
      rethrow;
    }
  }

  /// Sync auction timer with server-side countdown
  /// Returns {timer: int, auctionPhase: int}
  Future<Map<String, dynamic>> tickAuctionTimer({required String roomId}) async {
    try {
      print('⏱️ [FunctionService] Calling timer function: ${AppwriteEnv.timerFunctionId}');
      
      final response = await _functions.createExecution(
        functionId: AppwriteEnv.timerFunctionId,
        body: jsonEncode({'roomId': roomId}),
      );

      print('   Response status: ${response.status}');
      
      final decoded = _decodeResponse(response);
      
      if (decoded['success'] != true) {
        final message = decoded['message'] ?? decoded['error'] ?? 'Timer sync failed';
        print('⚠️ [FunctionService] Timer sync failed: $message');
        throw Exception(message);
      }
      
      return decoded;
    } catch (e, st) {
      print('❌ [FunctionService] Timer function error: $e');
      print('   Stack: $st');
      rethrow;
    }
  }

  /// Decode function response safely
  /// Handles both JSON responses and plain text
  Map<String, dynamic> _decodeResponse(models.Execution execution) {
    try {
      // Check for function execution errors
      if (execution.status == 'failed') {
        return {
          'success': false,
          'error': 'Function execution failed',
          'details': execution.responseBody,
        };
      }

      // If response body is empty, consider it successful based on status
      if (execution.responseBody.isEmpty) {
        return {
          'success': execution.status == 'completed',
          'message': 'No response body',
        };
      }

      // Try to parse as JSON
      final decoded = jsonDecode(execution.responseBody);
      if (decoded is Map<String, dynamic>) {
        return decoded;
      }

      // If response is not a Map, wrap it
      return {
        'success': execution.status == 'completed',
        'response': decoded,
      };
    } catch (parseError) {
      print('⚠️ [FunctionService] Failed to decode response: $parseError');
      print('   Raw response: "${execution.responseBody}"');
      return {
        'success': false,
        'error': 'Failed to parse function response',
        'parseError': parseError.toString(),
        'rawResponse': execution.responseBody,
      };
    }
  }
}

