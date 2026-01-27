import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';

class FlightTicket {
  final String rawData;
  final String passengerName;
  final String pnr;
  final String from;
  final String to;
  final String carrier;
  final String flightNumber;
  final DateTime flightDate;
  final String seatClass;
  final String seatNumber;

  // Mutable fields for API enrichment
  String? apiDepTerminal;
  String? apiArrTerminal;
  DateTime? apiDepTimeUtc;
  DateTime? apiArrTimeUtc;
  String? apiStatus;

  FlightTicket({
    required this.rawData,
    required this.passengerName,
    required this.pnr,
    required this.from,
    required this.to,
    required this.carrier,
    required this.flightNumber,
    required this.flightDate,
    required this.seatClass,
    required this.seatNumber,
  });

  String get dateFormatted => DateFormat('dd MMM').format(flightDate);
}

class BoardingPassParser {
  /// Parses standard M1 (IATA) format from barcode string.
  static FlightTicket? parse(String scannedData) {
    // 1. Sanitize: Remove common prefixes or accidental whitespace
    String cleanData = scannedData.trim();
    if (cleanData.toLowerCase().startsWith('[pdf417]')) {
      cleanData = cleanData.substring(8).trim();
    }

    if (!cleanData.startsWith('M1')) {
      return null;
    }

    try {
      // IATA BCBP Regex (Relaxed for real-world variations)
      // Group 1: Name (Variable length, stops at double space or before PNR)
      // Group 2: PNR (6-8 Alphanumeric)
      // Group 3: Origin (3 chars)
      // Group 4: Dest (3 chars)
      // Group 5: Carrier (2-3 chars)
      // Group 6: Flight No (3-5 digits, allows space padding)
      // Group 7: Julian Date (3 digits)
      // Group 8: Class (1 char)
      // Group 9: Seat (3-4 chars, e.g., 012A, 000Y)
      final RegExp regex = RegExp(
        r'M1'
        r'([A-Z\/\s]+?)' // 1. Name (Non-greedy)
        r'\s+' // Separator (At least one space)
        r'([A-Z0-9]{6,8})' // 2. PNR
        r'\s*' // Optional space
        r'([A-Z]{3})' // 3. Origin
        r'([A-Z]{3})' // 4. Dest
        r'([A-Z0-9]{2,3})' // 5. Carrier
        r'\s*' // Optional space
        r'([0-9]{3,5})' // 6. Flight No
        r'\s*' // Optional space
        r'([0-9]{3})' // 7. Julian Date
        r'([A-Z])' // 8. Class
        r'([A-Z0-9]{3,4})', // 9. Seat Code
        caseSensitive: false,
      );

      final match = regex.firstMatch(cleanData);

      if (match != null) {
        String rawName = match.group(1)?.trim() ?? "Unknown";
        String pnr = match.group(2)?.trim() ?? "Unknown";
        String from = match.group(3)?.trim() ?? "Unknown";
        String to = match.group(4)?.trim() ?? "Unknown";
        String carrier = match.group(5)?.trim() ?? "Unknown";
        String flightNo = match.group(6)?.trim() ?? "Unknown";
        String julianDate = match.group(7)?.trim() ?? "000";
        String rawClass = match.group(8)?.trim() ?? "?";
        String rawSeat = match.group(9)?.trim() ?? "";

        // --- Logic: Handle "No Seat Selected" cases ---
        String displaySeat;
        // Common patterns for "No Seat": "000", "000Y", "INF" (Infant)
        if (rawSeat.startsWith('000') || rawSeat == 'INF' || rawSeat.isEmpty) {
          displaySeat = "Unassigned";
        } else {
          // Standard seat: Strip leading zeros (e.g., "012A" -> "12A")
          displaySeat = rawSeat.replaceFirst(RegExp(r'^0+'), '');
        }

        return FlightTicket(
          rawData: cleanData,
          passengerName: _formatName(rawName),
          pnr: pnr,
          from: from,
          to: to,
          carrier: carrier,
          flightNumber: flightNo,
          flightDate: _parseJulianDate(julianDate),
          seatClass: _formatClass(rawClass),
          seatNumber: displaySeat,
        );
      }
    } catch (e) {
      debugPrint("Parsing Error: $e");
    }
    return null;
  }

  static String _formatClass(String code) {
    const Map<String, String> classMap = {
      'F': 'First Class',
      'A': 'First Class', // Discounted
      'P': 'First Class', // Premium
      'J': 'Business',
      'C': 'Business',
      'D': 'Business',
      'I': 'Business',
      'Z': 'Business',
      'W': 'Premium Economy',
      'E': 'Premium Economy', // Sometimes Shuttle
      'Y': 'Economy',
      'B': 'Economy',
      'H': 'Economy',
      'K': 'Economy',
      'L': 'Economy',
      'M': 'Economy',
      'N': 'Economy', // Often Basic Economy
      'Q': 'Economy',
      'S': 'Economy',
      'V': 'Economy',
      'X': 'Economy', // Award
      'G': 'Economy', // Group
    };
    String upper = code.toUpperCase();
    return classMap[upper] != null
        ? "${classMap[upper]} ($upper)"
        : "Class $upper";
  }

  static DateTime _parseJulianDate(String julianString) {
    try {
      int dayOfYear = int.parse(julianString);
      final now = DateTime.now();

      // 1. Create a "Today" object with time stripped for accurate date comparison
      final DateTime today = DateTime(now.year, now.month, now.day);

      // 2. Calculate the date assuming it falls in the CURRENT year
      DateTime candidateDate =
          DateTime(now.year, 1, 1).add(Duration(days: dayOfYear - 1));

      // 3. Apply "Nearest Future" Logic:
      // If the calculated date is strictly in the past (before today),
      // it must be for the next year (e.g., scanning a Jan flight in Dec).
      // If it is today or future, we keep the current year.
      if (candidateDate.isBefore(today)) {
        return DateTime(now.year + 1, 1, 1).add(Duration(days: dayOfYear - 1));
      }

      return candidateDate;
    } catch (e) {
      // Fallback
      return DateTime.now();
    }
  }

  static String _formatName(String raw) {
    if (!raw.contains('/')) return raw;
    List<String> parts = raw
        .split('/')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty && e.toLowerCase() != 'null')
        .toList();

    if (parts.isEmpty) return raw;

    parts = parts.map((e) {
      if (e.length <= 1) return e.toUpperCase();
      return e[0].toUpperCase() + e.substring(1).toLowerCase();
    }).toList();

    // Standard IATA: SURNAME/FIRSTNAME
    if (parts.length == 2) return "${parts[1]} ${parts[0]}";
    // Sometimes: SURNAME/FIRSTNAME/TITLE
    if (parts.length >= 3) return "${parts[1]} ${parts[0]}";

    return parts.join(" ");
  }
}
