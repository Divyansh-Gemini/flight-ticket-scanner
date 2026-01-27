import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:intl/intl.dart';

class ApiFlightDetails {
  final String? depTerminal;
  final String? arrTerminal;
  final DateTime? depTimeUtc;
  final DateTime? arrTimeUtc;

  ApiFlightDetails({
    this.depTerminal,
    this.arrTerminal,
    this.depTimeUtc,
    this.arrTimeUtc,
  });
}

class FlightApiService {
  // Uses --dart-define=RAPID_API_KEY=xyz
  static const String _apiKey = String.fromEnvironment('RAPID_API_KEY');
  static const String _apiHost = 'aerodatabox.p.rapidapi.com';

  static Future<ApiFlightDetails?> fetchDetails(
      String carrier, String number, DateTime date) async {
    // API requires YYYY-MM-DD
    final String dateStr = DateFormat('yyyy-MM-dd').format(date);
    // Remove spaces from flight number (e.g., "AI 123" -> "AI123")
    final String flightNum = "$carrier$number".replaceAll(" ", "");

    debugPrint("API Request: GET flights/number/$flightNum/$dateStr");

    final Uri url = Uri.parse(
      'https://aerodatabox.p.rapidapi.com/flights/number/$flightNum/$dateStr?withAircraftImage=false&withLocation=false&withFlightPlan=false&dateLocalRole=Both',
    );

    try {
      final response = await http.get(
        url,
        headers: {
          'x-rapidapi-host': _apiHost,
          'x-rapidapi-key': _apiKey,
        },
      );

      debugPrint("API Response: ${response.statusCode}");

      if (response.statusCode == 200) {
        final List<dynamic> data = jsonDecode(response.body);
        if (data.isNotEmpty) {
          final flight = data[0];
          debugPrint("API Success: Found data for $flightNum");

          return ApiFlightDetails(
            depTerminal: flight['departure']?['terminal'],
            arrTerminal: flight['arrival']?['terminal'],
            depTimeUtc:
                _parseUtcTime(flight['departure']?['scheduledTime']?['utc']),
            arrTimeUtc:
                _parseUtcTime(flight['arrival']?['scheduledTime']?['utc']),
          );
        } else {
          debugPrint("API Warning: 200 OK but empty list returned.");
        }
      } else {
        debugPrint("API Error: Body -> ${response.body}");
      }
    } catch (e) {
      debugPrint("API Exception: $e");
    }
    return null;
  }

  static DateTime? _parseUtcTime(String? timeStr) {
    if (timeStr == null) return null;
    try {
      // Dart ISO-8601 parser handles 'Z' suffix correctly for UTC
      return DateTime.parse(timeStr);
    } catch (e) {
      return null;
    }
  }
}
