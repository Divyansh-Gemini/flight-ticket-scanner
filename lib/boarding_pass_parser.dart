class FlightTicket {
  final String rawData;
  final String passengerName;
  final String pnr;
  final String from;
  final String to;
  final String carrier;
  final String flightNumber;

  FlightTicket({
    required this.rawData,
    required this.passengerName,
    required this.pnr,
    required this.from,
    required this.to,
    required this.carrier,
    required this.flightNumber,
  });

  @override
  String toString() {
    return 'Passenger: $passengerName\nPNR: $pnr\nRoute: $from -> $to\nFlight: $carrier $flightNumber';
  }
}

class BoardingPassParser {
  /// Tries to parse the scanned text. Returns a [FlightTicket] if valid, null otherwise.
  static FlightTicket? parse(String scannedData) {
    // 1. Basic Validation: IATA boarding passes always start with 'M1'
    if (!scannedData.startsWith('M1')) {
      return null;
    }

    try {
      // 2. Regex Strategy
      // M1                 -> Start anchor
      // ([A-Z\/\s]+?)      -> Name Group (Capture 1)
      // \s+                -> Separator
      // ([A-Z0-9]{6,8})    -> PNR (Capture 2)
      // \s* -> Optional space
      // ([A-Z]{3})         -> Origin (Capture 3)
      // ([A-Z]{3})         -> Destination (Capture 4)
      // ([A-Z0-9]{2,3})    -> Carrier (Capture 5)
      // \s* -> Optional space
      // ([0-9]{3,5})       -> Flight Number (Capture 6)
      final RegExp regex = RegExp(
        r'M1([A-Z\/\s]+?)\s+([A-Z0-9]{6,8})\s*([A-Z]{3})([A-Z]{3})([A-Z0-9]{2,3})\s*([0-9]{3,5})',
        caseSensitive: false,
      );

      final match = regex.firstMatch(scannedData);

      if (match != null) {
        String rawName = match.group(1)?.trim() ?? "Unknown";
        String pnr = match.group(2)?.trim() ?? "Unknown";
        String from = match.group(3)?.trim() ?? "Unknown";
        String to = match.group(4)?.trim() ?? "Unknown";
        String carrier = match.group(5)?.trim() ?? "Unknown";
        String flightNo = match.group(6)?.trim() ?? "Unknown";

        // Logic to handle "Last/Middle/First" and "null" strings
        String formattedName = _formatName(rawName);

        return FlightTicket(
          rawData: scannedData,
          passengerName: formattedName,
          pnr: pnr,
          from: from,
          to: to,
          carrier: carrier,
          flightNumber: flightNo,
        );
      }
    } catch (e) {
      print("Parsing Error: $e");
    }
    return null;
  }

  /// Handles name formatting logic:
  /// 1. Splits by '/'
  /// 2. Removes "null" or empty parts
  /// 3. Reorders based on count:
  ///    - 2 parts: "First Last"
  ///    - 3 parts: "First Middle Last"
  static String _formatName(String raw) {
    if (!raw.contains('/')) return raw;

    // 1. Split and Filter
    List<String> parts = raw
        .split('/')
        .map((e) => e.trim()) // Remove whitespace around parts
        .where((e) {
      // Filter out "null" (case-insensitive) and empty strings
      final lower = e.toLowerCase();
      return e.isNotEmpty && lower != 'null';
    }).toList();

    if (parts.isEmpty) return raw;

    // 2. Capitalize parts (Optional UI enhancement)
    // Converts "DIVYANSH" -> "Divyansh"
    parts = parts.map((e) {
      if (e.length <= 1) return e.toUpperCase();
      return e[0].toUpperCase() + e.substring(1).toLowerCase();
    }).toList();

    // 3. Reorder Logic
    // Case A: [Last, First] -> "First Last"
    if (parts.length == 2) {
      return "${parts[1]} ${parts[0]}";
    }
    // Case B: [Last, Middle, First] -> "First Middle Last"
    else if (parts.length >= 3) {
      return "${parts[2]} ${parts[1]} ${parts[0]}";
    }

    // Default: Return joined parts (e.g., just "Last")
    return parts.join(" ");
  }
}
