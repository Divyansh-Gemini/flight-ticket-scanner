class FlightTicket {
  final String rawData;
  final String passengerName;
  final String pnr;
  final String from;
  final String to;
  final String carrier;
  final String flightNumber;
  final String dateFormatted;
  final String seatClass;
  final String seatNumber;

  FlightTicket({
    required this.rawData,
    required this.passengerName,
    required this.pnr,
    required this.from,
    required this.to,
    required this.carrier,
    required this.flightNumber,
    required this.dateFormatted,
    required this.seatClass,
    required this.seatNumber,
  });
}

class BoardingPassParser {
  static FlightTicket? parse(String scannedData) {
    if (!scannedData.startsWith('M1')) {
      return null;
    }

    try {
      // Regex captures: Name, PNR, Origin, Dest, Carrier, FlightNo, Date(Julian), Class, Seat
      final RegExp regex = RegExp(
        r'M1([A-Z\/\s]+?)\s+([A-Z0-9]{6,8})\s*([A-Z]{3})([A-Z]{3})([A-Z0-9]{2,3})\s*([0-9]{3,5})\s*([0-9]{3})([A-Z])([A-Z0-9]{4})',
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
        String julianDate = match.group(7)?.trim() ?? "000";
        String rawClass = match.group(8)?.trim() ?? "?";
        String seatNum = match.group(9)?.trim() ?? "-";

        // Format seat number (remove leading zeros, e.g. "007D" -> "7D")
        seatNum = seatNum.replaceFirst(RegExp(r'^0+'), '');

        String formattedName = _formatName(rawName);
        String readableDate = _parseJulianDate(julianDate);

        // Map Class Code (Y -> Economy)
        String readableClass = _formatClass(rawClass);

        return FlightTicket(
          rawData: scannedData,
          passengerName: formattedName,
          pnr: pnr,
          from: from,
          to: to,
          carrier: carrier,
          flightNumber: flightNo,
          dateFormatted: readableDate,
          seatClass: readableClass,
          seatNumber: seatNum,
        );
      }
    } catch (e) {
      print("Parsing Error: $e");
    }
    return null;
  }

  /// Maps IATA single-letter codes to human-readable names.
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

    String upperCode = code.toUpperCase();
    String? name = classMap[upperCode];

    // Returns "Economy" or just "Y" if unknown
    return name ?? upperCode;
  }

  static String _parseJulianDate(String julianString) {
    try {
      int dayOfYear = int.parse(julianString);
      final now = DateTime.now();
      final date = DateTime(now.year, 1, 1).add(Duration(days: dayOfYear - 1));
      const months = [
        "Jan",
        "Feb",
        "Mar",
        "Apr",
        "May",
        "Jun",
        "Jul",
        "Aug",
        "Sep",
        "Oct",
        "Nov",
        "Dec"
      ];
      return "${date.day} ${months[date.month - 1]}";
    } catch (e) {
      return "Unknown";
    }
  }

  static String _formatName(String raw) {
    if (!raw.contains('/')) return raw;
    List<String> parts = raw.split('/').map((e) => e.trim()).where((e) {
      final lower = e.toLowerCase();
      return e.isNotEmpty && lower != 'null';
    }).toList();

    if (parts.isEmpty) return raw;

    parts = parts.map((e) {
      if (e.length <= 1) return e.toUpperCase();
      return e[0].toUpperCase() + e.substring(1).toLowerCase();
    }).toList();

    if (parts.length == 2) return "${parts[1]} ${parts[0]}";
    if (parts.length >= 3) return "${parts[2]} ${parts[1]} ${parts[0]}";
    return parts.join(" ");
  }
}
