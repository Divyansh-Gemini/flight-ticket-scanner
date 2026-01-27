import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:google_mlkit_barcode_scanning/google_mlkit_barcode_scanning.dart';
import 'package:intl/intl.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pdfx/pdfx.dart';

import 'boarding_pass_parser.dart';
import 'flight_api_service.dart';

void main() {
  runApp(const MaterialApp(
    title: 'File Barcode Scanner',
    debugShowCheckedModeBanner: false,
    home: FileScannerScreen(),
  ));
}

class FileScannerScreen extends StatefulWidget {
  const FileScannerScreen({super.key});

  @override
  State<FileScannerScreen> createState() => _FileScannerScreenState();
}

class _FileScannerScreenState extends State<FileScannerScreen> {
  // Constants
  final Color _primaryColor = Colors.indigo;
  final BarcodeScanner _barcodeScanner = BarcodeScanner(
    formats: [BarcodeFormat.all],
  );

  // State Variables
  bool _isScanning = false;
  bool _isLoadingApi = false;
  String? _statusMessage;

  List<FlightTicket> _foundTickets = [];

  List<String> _otherScanResults = [];
  String? _selectedFileName;

  @override
  void dispose() {
    _barcodeScanner.close();
    super.dispose();
  }

  // ---------------------------------------------------------------------------
  // LOGIC SECTION
  // ---------------------------------------------------------------------------

  Future<void> _pickAndScanFile() async {
    debugPrint("User initiated file picker.");
    _resetState(message: "Selecting file...");

    try {
      final FilePickerResult? result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['pdf', 'jpg', 'jpeg', 'png'],
      );

      if (result == null || result.files.single.path == null) {
        debugPrint("File picker canceled.");
        _resetState(message: "No file selected");
        return;
      }

      final String filePath = result.files.single.path!;
      final String extension =
          result.files.single.extension?.toLowerCase() ?? '';

      setState(() {
        _isScanning = true;
        _selectedFileName = result.files.single.name;
      });

      if (extension == 'pdf') {
        await _processPdfFile(filePath);
      } else {
        await _processImageFile(filePath);
      }
    } catch (e) {
      debugPrint("Error in _pickAndScanFile: $e");
      _resetState(message: "Error: ${e.toString()}");
    }
  }

  Future<void> _processImageFile(String path) async {
    setState(() => _statusMessage = "Scanning image...");
    try {
      final inputImage = InputImage.fromFilePath(path);
      final barcodes = await _barcodeScanner.processImage(inputImage);
      await _processFoundBarcodes(barcodes);
    } catch (e) {
      debugPrint("Image scan error: $e");
      _resetState(message: "Failed to scan image: $e");
    }
  }

  Future<void> _processPdfFile(String path) async {
    setState(() => _statusMessage = "Opening PDF...");
    try {
      final document = await PdfDocument.openFile(path);
      final int pageCount = document.pagesCount;
      List<Barcode> allBarcodes = [];
      final tempDir = await getTemporaryDirectory();

      for (int i = 1; i <= pageCount; i++) {
        if (!mounted) return;
        setState(() => _statusMessage = "Scanning page $i of $pageCount...");

        final page = await document.getPage(i);
        final pageImage = await page.render(
          width: page.width * 5,
          height: page.height * 5,
          format: PdfPageImageFormat.png,
          backgroundColor: '#FFFFFF',
        );
        await page.close();

        if (pageImage != null) {
          final tempFile = File('${tempDir.path}/temp_scan_page_$i.png');
          await tempFile.writeAsBytes(pageImage.bytes);

          final inputImage = InputImage.fromFilePath(tempFile.path);
          final barcodes = await _barcodeScanner.processImage(inputImage);
          allBarcodes.addAll(barcodes);

          await tempFile.delete();
        }
      }
      await document.close();
      await _processFoundBarcodes(allBarcodes);
    } catch (e, stack) {
      debugPrintStack(stackTrace: stack);
      _resetState(message: "Failed to process PDF: $e");
    }
  }

  /// Iterates all barcodes to find unique flights
  Future<void> _processFoundBarcodes(List<Barcode> barcodes) async {
    if (!mounted) return;

    if (barcodes.isEmpty) {
      _resetState(message: "No codes found.");
      return;
    }

    List<FlightTicket> validTickets = [];
    List<String> others = [];
    Set<String> uniqueFlightIds = {}; // For deduplication

    debugPrint("Processing ${barcodes.length} barcode(s)...");

    for (var code in barcodes) {
      final String rawValue = code.rawValue ?? "";

      // Attempt parse
      FlightTicket? ticket = BoardingPassParser.parse(rawValue);

      if (ticket != null) {
        // We create a unique key based on Flight Number + Date + Origin
        // This handles cases where the same boarding pass has 2 QR codes for the same flight.
        String uniqueKey = "${ticket.carrier}${ticket.flightNumber}_${ticket.dateFormatted}_${ticket.from}";

        if (!uniqueFlightIds.contains(uniqueKey)) {
          uniqueFlightIds.add(uniqueKey);
          validTickets.add(ticket);
        } else {
          debugPrint("Duplicate ticket found (and skipped): $uniqueKey");
        }
      }

      if (rawValue.isNotEmpty) {
        others.add("[${code.format.name}] $rawValue");
      }
    }

    setState(() {
      _isScanning = false;
      _statusMessage = validTickets.isEmpty ? "No valid boarding pass data found." : null;
      _foundTickets = validTickets;
      _otherScanResults = others;
    });

    if (validTickets.isNotEmpty) {
      debugPrint("Found ${validTickets.length} unique tickets. Fetching API details...");
      await _fetchApiDetailsForList(validTickets);
    }
  }

  /// Fetches API details for ALL found tickets sequentially with Rate Limiting
  Future<void> _fetchApiDetailsForList(List<FlightTicket> tickets) async {
    setState(() => _isLoadingApi = true);

    for (int i = 0; i < tickets.length; i++) {
      // 1. Safety Check: Stop if user left the screen
      if (!mounted) return;

      // 2. RATE LIMITING LOGIC
      // If this is not the first request, wait to respect the 1 req/sec limit.
      // We use 1200ms (1.2s) to be safe and account for network jitter.
      if (i > 0) {
        debugPrint("Rate Limit: Pausing for 1.2s before next API call...");
        await Future.delayed(const Duration(milliseconds: 1200));
      }

      var ticket = tickets[i];

      // 3. Perform the fetch
      final details = await FlightApiService.fetchDetails(
        ticket.carrier,
        ticket.flightNumber,
        ticket.flightDate,
      );

      // 4. Update UI if screen is still valid
      if (mounted) {
        setState(() {
          if (details != null) {
            ticket.apiDepTerminal = details.depTerminal;
            ticket.apiArrTerminal = details.arrTerminal;
            ticket.apiDepTimeUtc = details.depTimeUtc;
            ticket.apiArrTimeUtc = details.arrTimeUtc;
            ticket.apiStatus = null; // Success
          } else {
            ticket.apiStatus = "Flight status unavailable.";
          }
        });
      }
    }

    if (mounted) {
      setState(() {
        _isLoadingApi = false;
        _statusMessage = null;
      });
    }
  }

  void _resetState({String? message}) {
    if (!mounted) return;
    setState(() {
      _isScanning = false;
      _isLoadingApi = false;
      _statusMessage = message;
      _foundTickets = [];
      _otherScanResults = [];
    });
  }

  // ---------------------------------------------------------------------------
  // UI SECTION
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text("DocuScanner"),
        backgroundColor: _primaryColor,
        foregroundColor: Colors.white,
      ),
      backgroundColor: Colors.grey[100],
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(20.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildHeader(),
            const SizedBox(height: 20),
            _buildScanButton(),
            const SizedBox(height: 20),
            if (_statusMessage != null) _buildInfoBox(_statusMessage!),

            // CHANGED: Render list of tickets
            if (_foundTickets.isNotEmpty && !_isScanning) ...[
              const SizedBox(height: 10),
              // Use collection for to generate widgets
              for (var ticket in _foundTickets) ...[
                _buildTicketCard(ticket),
                const SizedBox(height: 20), // Spacing between multiple tickets
              ]
            ],

            if (_otherScanResults.isNotEmpty && !_isScanning)
              _buildRawDataSection(),
          ],
        ),
      ),
    );
  }

  Widget _buildHeader() {
    return Column(
      children: [
        Icon(Icons.document_scanner_outlined, size: 64, color: _primaryColor),
        const SizedBox(height: 10),
        if (_selectedFileName != null)
          Text(
            "File: $_selectedFileName",
            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
            overflow: TextOverflow.ellipsis,
          ),
      ],
    );
  }

  Widget _buildScanButton() {
    return ElevatedButton.icon(
      onPressed: _isScanning ? null : _pickAndScanFile,
      icon: _isScanning
          ? const SizedBox(
          width: 20,
          height: 20,
          child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
          : const Icon(Icons.file_open),
      label: Text(_isScanning ? "Processing..." : "Select Image or PDF"),
      style: ElevatedButton.styleFrom(
        backgroundColor: _primaryColor,
        foregroundColor: Colors.white,
        padding: const EdgeInsets.symmetric(vertical: 16),
        textStyle: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    );
  }

  Widget _buildInfoBox(String text) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.blue[50],
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.blue.shade200),
      ),
      child: Row(
        children: [
          const Icon(Icons.info_outline, color: Colors.blue),
          const SizedBox(width: 10),
          Expanded(child: Text(text, style: const TextStyle(color: Colors.blueAccent))),
        ],
      ),
    );
  }

  Widget _buildTicketCard(FlightTicket ticket) {
    return Card(
      elevation: 4,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          Container(
            padding: const EdgeInsets.all(16),
            color: _primaryColor,
            child: Row(
              children: [
                const Icon(Icons.airplanemode_active, color: Colors.white),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        // Distinguish flights if there are multiple
                        _foundTickets.length > 1 ? "Flight Leg" : "Boarding Pass Found",
                        style: const TextStyle(color: Colors.white70, fontSize: 12),
                      ),
                      Text("${ticket.carrier} ${ticket.flightNumber}",
                          style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 16)),
                    ],
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(color: Colors.white24, borderRadius: BorderRadius.circular(4)),
                  child: Text(ticket.pnr, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                )
              ],
            ),
          ),

          // API Status / Error Bar (Specific to this ticket)
          if (ticket.apiStatus != null)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 16),
              color: Colors.orange.shade50,
              child: Row(
                children: [
                  Icon(Icons.info_outline, size: 14, color: Colors.orange.shade800),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(ticket.apiStatus!, style: TextStyle(fontSize: 11, color: Colors.orange.shade800)),
                  ),
                ],
              ),
            ),

          Padding(
            padding: const EdgeInsets.all(20.0),
            child: Column(
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    _buildAirportCode(ticket.from, "Origin", _formatTerminal(ticket.apiDepTerminal)),
                    const Icon(Icons.arrow_forward, color: Colors.grey),
                    _buildAirportCode(ticket.to, "Destination", _formatTerminal(ticket.apiArrTerminal)),
                  ],
                ),
                const SizedBox(height: 20),
                if (ticket.apiDepTimeUtc != null) ...[
                  _buildDateTimeRow("Departure", _formatDateTimeIST(ticket.apiDepTimeUtc)),
                  const SizedBox(height: 12),
                  _buildDateTimeRow("Arrival", _formatDateTimeIST(ticket.apiArrTimeUtc)),
                ] else ...[
                  _buildDateTimeRow("Departure Date", "${ticket.dateFormatted} ${DateTime.now().year}"),
                  const SizedBox(height: 4),
                  Align(
                    alignment: Alignment.centerRight,
                    child: Text("(Exact time not in barcode)", style: TextStyle(fontSize: 10, color: Colors.grey.shade600, fontStyle: FontStyle.italic)),
                  ),
                ],
                const Divider(height: 30),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(child: _buildDetailItem("Passenger", ticket.passengerName)),
                  ],
                ),
                const SizedBox(height: 16),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(child: _buildDetailItem("Class", ticket.seatClass)),
                    _buildDetailItem("Seat", ticket.seatNumber),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRawDataSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 20),
        const Text("Raw Scan Data:", style: TextStyle(fontWeight: FontWeight.bold, color: Colors.grey)),
        const SizedBox(height: 10),
        ListView.separated(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          itemCount: _otherScanResults.length,
          separatorBuilder: (_, __) => const SizedBox(height: 10),
          itemBuilder: (context, index) => Card(
            elevation: 1,
            color: Colors.white,
            child: Padding(
              padding: const EdgeInsets.all(12.0),
              child: SelectableText(_otherScanResults[index], style: const TextStyle(fontSize: 12, color: Colors.grey)),
            ),
          ),
        ),
      ],
    );
  }

  // --- Helpers ---

  Widget _buildDateTimeRow(String label, String value) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(label, style: const TextStyle(fontSize: 12, color: Colors.grey, fontWeight: FontWeight.bold)),
        Text(value, style: TextStyle(fontSize: 14, color: _primaryColor, fontWeight: FontWeight.w600)),
      ],
    );
  }

  Widget _buildAirportCode(String code, String label, String terminal) {
    return Column(
      children: [
        Text(code, style: TextStyle(fontSize: 28, fontWeight: FontWeight.w900, color: _primaryColor)),
        if (terminal != "-")
          Container(
            margin: const EdgeInsets.only(top: 4),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            decoration: BoxDecoration(color: Colors.orange.shade100, borderRadius: BorderRadius.circular(4)),
            child: Text(terminal, style: TextStyle(fontSize: 12, color: Colors.orange.shade900, fontWeight: FontWeight.bold)),
          ),
        const SizedBox(height: 4),
        Text(label, style: const TextStyle(fontSize: 10, color: Colors.grey)),
      ],
    );
  }

  Widget _buildDetailItem(String label, String value) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: const TextStyle(fontSize: 12, color: Colors.grey)),
        const SizedBox(height: 4),
        Text(value, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Colors.black87)),
      ],
    );
  }

  String _formatDateTimeIST(DateTime? utcTime) {
    if (utcTime == null) return "--";
    final istTime = utcTime.add(const Duration(hours: 5, minutes: 30));
    return DateFormat('dd MMMM yyyy h:mm a').format(istTime);
  }

  String _formatTerminal(String? term) {
    if (term == null) return "-";
    if (RegExp(r'^\d+$').hasMatch(term)) return "T$term";
    return term;
  }
}