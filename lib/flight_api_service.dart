import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:intl/intl.dart';

class ApiFlightDetails {
  final String? depTerminal;
  final String? arrTerminal;
  final DateTime? depTimeUtc; // Changed to explicitly store UTC
  final DateTime? arrTimeUtc; // Changed to explicitly store UTC

  ApiFlightDetails({
    this.depTerminal,
    this.arrTerminal,
    this.depTimeUtc,
    this.arrTimeUtc,
  });
}

class FlightApiService {
  static const String _apiKey = String.fromEnvironment('RAPID_API_KEY');
  static const String _apiHost = 'aerodatabox.p.rapidapi.com';

  static Future<ApiFlightDetails?> fetchDetails(
      String carrier, String number, DateTime date) async {

    final String dateStr = DateFormat('yyyy-MM-dd').format(date);
    final String flightNum = "$carrier$number".replaceAll(" ", "");

    debugPrint("fetchDetails: date: $date");
    debugPrint("fetchDetails: dateStr: $dateStr");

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

      debugPrint("fetchDetails: response body: ${response.body}");
      debugPrint("fetchDetails: response statusCode: ${response.statusCode}");

      if (response.statusCode == 200) {
        final List<dynamic> data = jsonDecode(response.body);
        if (data.isNotEmpty) {
          final flight = data[0];

          return ApiFlightDetails(
            depTerminal: flight['departure']?['terminal'],
            arrTerminal: flight['arrival']?['terminal'],
            // Parse the 'utc' field specifically
            // API Format example: "2026-03-15 23:20Z"
            depTimeUtc:
                _parseUtcTime(flight['departure']?['scheduledTime']?['utc']),
            arrTimeUtc:
                _parseUtcTime(flight['arrival']?['scheduledTime']?['utc']),
          );
        }
      }
    } catch (e) {
      print("API Exception: $e");
    }
    return null;
  }

  static DateTime? _parseUtcTime(String? timeStr) {
    if (timeStr == null) return null;
    try {
      // Parsing "Z" time automatically sets isUtc = true in Dart
      return DateTime.parse(timeStr);
    } catch (e) {
      return null;
    }
  }
}
