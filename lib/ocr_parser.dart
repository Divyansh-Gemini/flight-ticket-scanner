import 'boarding_pass_parser.dart';

class OcrParser {
  static FlightTicket? parseFromText(String text) {
    // 0. CLEANING: Normalize text for parsing
    String cleanText = text
        .replaceAll(RegExp(r'Al(?=\d)'), 'AI') // Fix OCR reading 'I' as 'l'
        .replaceAll('BOOKINGREFERENGE', 'Booking Reference')
        .replaceAll('|', '')
        .replaceAll(RegExp(r'[\r\n]+'), '\n');

    // --- 1. NAME EXTRACTION (THE FIX) ---
    String name = "Passenger";

    // Strategy A: Slash Format (Gemini / Divyansh Mr)
    final slashRegex =
        RegExp(r'([A-Z]+)\s*/\s*([A-Z\s]+)', caseSensitive: false);

    // Strategy B: Title Format (Mr Mukul Ishwar)
    final titleRegex = RegExp(r'(?:MR|MS|MRS|MSTR|DR)\.?\s+([A-Z\s]{3,30})',
        caseSensitive: false);

    final slashMatch = slashRegex.firstMatch(cleanText);
    final titleMatch = titleRegex.firstMatch(cleanText);

    if (slashMatch != null) {
      String first = slashMatch
          .group(2)!
          .replaceAll(RegExp(r'(MR|MS|MRS|MSTR)', caseSensitive: false), '')
          .trim();
      String last = slashMatch.group(1)!.trim();
      name = "${_toTitleCase(first)} ${_toTitleCase(last)}";
    } else if (titleMatch != null) {
      name = _toTitleCase(
          titleMatch.group(1)!.trim().split('\n')[0]); // Take only first line
    } else {
      // Fallback: The name is often on the 2nd or 3rd line of the scan
      List<String> lines = cleanText.split('\n');
      if (lines.length > 2) name = _toTitleCase(lines[2].trim());
    }

    // --- 2. PNR EXTRACTION ---
    final pnrBlocklist = [
      'TCKET',
      'ICKET',
      'SEAT',
      'GATE',
      'DATE',
      'TIME',
      'ZONE',
      'SEQ',
      'REF',
      'AIRLINE'
    ];
    String pnr = "UNKNOWN";

    final pnrLabelRegex = RegExp(
        r'(?:PNR|REF|RELOC|BOOKING|Ref)\s*[:\s-]*([A-Z0-9]{5,6})\b',
        caseSensitive: false);
    final pnrMatch = pnrLabelRegex.firstMatch(cleanText);

    if (pnrMatch != null) {
      String candidate = pnrMatch.group(1)!.toUpperCase();
      if (!pnrBlocklist.contains(candidate)) pnr = candidate;
    }

    // --- 3. DATES & TIMES ---
    final dateRegex = RegExp(
        r'(\d{1,2})[\s,.-]*([A-Za-z]{3})[a-z]*[\s,.-]*(\d{4})',
        caseSensitive: false);
    final dateMatches = dateRegex.allMatches(cleanText);
    DateTime flightDate =
        dateMatches.isNotEmpty ? _parseDate(dateMatches.first) : DateTime.now();

    final timeRegex = RegExp(r'\b([0-2]?\d)[:.]([0-5]\d)\b');
    List<DateTime> foundDateTimes = [];
    for (var m in timeRegex.allMatches(cleanText)) {
      int hour = int.parse(m.group(1)!);
      int minute = int.parse(m.group(2)!);
      foundDateTimes.add(DateTime(
          flightDate.year, flightDate.month, flightDate.day, hour, minute));
    }

    // Sort times to distinguish Departure (earlier) from Arrival (later)
    if (foundDateTimes.isNotEmpty) {
      foundDateTimes.sort();
    }

    // --- 4. TERMINALS ---
    final termRegex =
        RegExp(r'(?:Terminal|T)[\s:.-]*(\d)', caseSensitive: false);
    final termMatches = termRegex.allMatches(cleanText).toList();
    String depTerm =
        termMatches.isNotEmpty ? "T${termMatches.first.group(1)}" : "-";
    String arrTerm =
        termMatches.length > 1 ? "T${termMatches[1].group(1)}" : "-";

    // --- 5. FLIGHT & AIRPORTS ---
    final flightRegex = RegExp(
        r'\b(AI|6E|SG|QP|UK|IX|I5|G8)\s?[-]?\s?([0-9]{3,4})\b',
        caseSensitive: false);
    final flightMatch = flightRegex.firstMatch(cleanText);

    // Simple Sector Extraction (AMD-BLR)
    final sectorRegex = RegExp(r'\b([A-Z]{3})\s*-\s*([A-Z]{3})\b');
    final sectorMatch = sectorRegex.firstMatch(cleanText);

    return FlightTicket(
      rawData: cleanText,
      passengerName: name,
      pnr: pnr,
      from: sectorMatch?.group(1) ?? _inferAirport(cleanText, isOrigin: true),
      to: sectorMatch?.group(2) ?? _inferAirport(cleanText, isOrigin: false),
      carrier: flightMatch?.group(1)?.toUpperCase() ?? "AIR",
      flightNumber: flightMatch?.group(2) ?? "000",
      flightDate: foundDateTimes.isNotEmpty ? foundDateTimes.first : flightDate,
      apiDepTerminal: depTerm,
      apiArrTerminal: arrTerm,
      apiArrTimeUtc: foundDateTimes.length > 1 ? foundDateTimes.last : null,
      seatClass:
          cleanText.toUpperCase().contains("ECONOMY") ? "Economy" : "Business",
      seatNumber: _extractSeat(cleanText),
    );
  }

  // --- HELPERS ---

  static String _toTitleCase(String text) {
    if (text.isEmpty) return text;
    return text.split(' ').map((word) {
      if (word.isEmpty) return word;
      return word[0].toUpperCase() + word.substring(1).toLowerCase();
    }).join(' ');
  }

  static String _inferAirport(String text, {required bool isOrigin}) {
    // Basic city mapping for Air India cases where codes are missing
    if (text.contains("DELHI")) return isOrigin ? "DEL" : "DEL";
    if (text.contains("BENGALURU")) return isOrigin ? "BLR" : "BLR";
    if (text.contains("AHMEDABAD")) return isOrigin ? "AMD" : "AMD";
    return "---";
  }

  static String _extractSeat(String text) {
    final seatRegex =
        RegExp(r'Seat\s*[:\s-]*([0-9]{1,2}[A-F])', caseSensitive: false);
    return seatRegex.firstMatch(text)?.group(1) ?? "XX";
  }

  static DateTime _parseDate(RegExpMatch match) {
    int day = int.parse(match.group(1)!);
    String monthStr = match.group(2)!.toLowerCase().substring(0, 3);
    int year = int.parse(match.group(3)!);
    Map<String, int> months = {
      'jan': 1,
      'feb': 2,
      'mar': 3,
      'apr': 4,
      'may': 5,
      'jun': 6,
      'jul': 7,
      'aug': 8,
      'sep': 9,
      'oct': 10,
      'nov': 11,
      'dec': 12
    };
    return DateTime(year, months[monthStr] ?? 1, day);
  }
}
