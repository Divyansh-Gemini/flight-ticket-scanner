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

  // Mutable fields enriched via API
  String? apiDepTerminal;
  String? apiArrTerminal;
  DateTime? apiDepTimeUtc;
  DateTime? apiArrTimeUtc;
  String? apiStatus; // Stores per-ticket error messages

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
    this.apiDepTerminal,
    this.apiArrTerminal,
    this.apiArrTimeUtc,
  });

  String get dateFormatted => DateFormat('dd MMM').format(flightDate);
}

class BoardingPassParser {
  /// Parses standard M1 (IATA BCBP) format from a raw barcode string.
  /// Returns null if format is not recognized.
  static FlightTicket? parse(String scannedData) {
    // 1. Sanitize input
    String cleanData = scannedData.trim();
    // Handle PDF417 specific headers often found in raw scans
    if (cleanData.toLowerCase().startsWith('[pdf417]')) {
      cleanData = cleanData.substring(8).trim();
    }

    // IATA tickets must start with 'M1' (Format code 'M', Leg count '1' usually)
    if (!cleanData.startsWith('M1')) {
      return null;
    }

    try {
      // 2. Regex Extraction
      // Note: This is a relaxed regex to handle printer misalignment or spacing issues
      final RegExp regex = RegExp(
        r'M1'
        r'([A-Z\/\s]+?)' // Group 1: Name (e.g. DOE/JOHN MR)
        r'\s+' // Separator
        r'([A-Z0-9]{6,8})' // Group 2: PNR
        r'\s*'
        r'([A-Z]{3})' // Group 3: Origin
        r'([A-Z]{3})' // Group 4: Destination
        r'([A-Z0-9]{2,3})' // Group 5: Carrier (e.g. AI or 6E)
        r'\s*'
        r'([0-9]{3,5})' // Group 6: Flight Number
        r'\s*'
        r'([0-9]{3})' // Group 7: Julian Date (Day of Year)
        r'([A-Z])' // Group 8: Class Code
        r'([A-Z0-9]{3,4})', // Group 9: Seat Code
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

        // 3. Post-Processing

        // Handle Seat
        String displaySeat;
        if (rawSeat.startsWith('000') || rawSeat == 'INF' || rawSeat.isEmpty) {
          displaySeat = "Unassigned";
        } else {
          // Remove leading zeros (e.g. 012A -> 12A)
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
          // Uses smart year logic
          seatClass: _formatClass(rawClass),
          seatNumber: displaySeat,
        );
      }
    } catch (e) {
      debugPrint("Parser: Error parsing BCBP data -> $e");
    }
    return null;
  }

  /// Maps IATA class codes to readable names (e.g. Y -> Economy)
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

  /// Converts Julian Date (Day of Year) to DateTime.
  /// Logic: If the calculated date is in the past relative to today, assume next year.
  static DateTime _parseJulianDate(String julianString) {
    try {
      int dayOfYear = int.parse(julianString);
      final now = DateTime.now();

      // Normalize today to remove time components
      final DateTime today = DateTime(now.year, now.month, now.day);

      // Calculate date based on Current Year
      DateTime candidateDate =
          DateTime(now.year, 1, 1).add(Duration(days: dayOfYear - 1));

      // If strict past, assume next year (e.g. scanning Jan 5th ticket on Dec 31st)
      if (candidateDate.isBefore(today)) {
        return DateTime(now.year + 1, 1, 1).add(Duration(days: dayOfYear - 1));
      }

      return candidateDate;
    } catch (e) {
      debugPrint("Parser: Julian Date error -> $e. Defaulting to Now.");
      return DateTime.now();
    }
  }

  /// Formats NAME/SURNAME into Title Case Name Surname
  static String _formatName(String raw) {
    if (!raw.contains('/')) return raw;

    List<String> parts = raw
        .split('/')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty && e.toLowerCase() != 'null')
        .toList();

    if (parts.isEmpty) return raw;

    // Capitalize
    parts = parts.map((e) {
      if (e.length <= 1) return e.toUpperCase();
      return e[0].toUpperCase() + e.substring(1).toLowerCase();
    }).toList();

    // Reorder: 1. Surname 2. Firstname -> Firstname Surname
    if (parts.length == 2) return "${parts[1]} ${parts[0]}";
    if (parts.length >= 3) {
      return "${parts[2]} ${parts[1]} ${parts[0]}"; // With Title
    }

    return parts.join(" ");
  }
}
