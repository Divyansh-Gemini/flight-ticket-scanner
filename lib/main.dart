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
  final BarcodeScanner _barcodeScanner = BarcodeScanner(
    formats: [BarcodeFormat.all],
  );

  bool _isScanning = false;
  bool _isLoadingApi = false;
  String? _statusMessage;
  String? _apiStatusMessage;
  FlightTicket? _foundTicket;
  List<String> _otherScanResults = [];
  String? _selectedFileName;

  @override
  void dispose() {
    _barcodeScanner.close();
    super.dispose();
  }

  Future<void> _pickAndScanFile() async {
    setState(() {
      _isScanning = true;
      _isLoadingApi = false;
      _foundTicket = null;
      _otherScanResults = [];
      _statusMessage = "Selecting file...";
      _selectedFileName = null;
    });

    try {
      final FilePickerResult? result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['pdf', 'jpg', 'jpeg', 'png'],
      );

      if (result == null || result.files.single.path == null) {
        _resetState("No file selected");
        return;
      }

      final String filePath = result.files.single.path!;
      final String extension =
          result.files.single.extension?.toLowerCase() ?? '';

      setState(() => _selectedFileName = result.files.single.name);

      if (extension == 'pdf') {
        await _processPdfFile(filePath);
      } else {
        await _processImageFile(filePath);
      }
    } catch (e) {
      _resetState("Error: ${e.toString()}");
    }
  }

  Future<void> _processImageFile(String path) async {
    setState(() => _statusMessage = "Scanning image...");
    try {
      final inputImage = InputImage.fromFilePath(path);
      final barcodes = await _barcodeScanner.processImage(inputImage);
      await _processFoundBarcodes(barcodes);
    } catch (e) {
      _resetState("Failed to scan image: $e");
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
        setState(() => _statusMessage = "Scanning page $i of $pageCount...");
        final page = await document.getPage(i);
        final double targetWidth = page.width * 5;
        final double targetHeight = page.height * 5;

        final pageImage = await page.render(
          width: targetWidth,
          height: targetHeight,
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
      _resetState("Failed to process PDF: $e");
    }
  }

  Future<void> _processFoundBarcodes(List<Barcode> barcodes) async {
    if (barcodes.isEmpty) {
      _resetState("No codes found.");
      return;
    }

    FlightTicket? detectedTicket;
    List<String> others = [];

    for (var code in barcodes) {
      final String rawValue = code.rawValue ?? "";
      if (detectedTicket == null) {
        detectedTicket = BoardingPassParser.parse(rawValue);
      }
      if (rawValue.isNotEmpty) {
        others.add("[${code.format.name}] $rawValue");
      }
    }

    setState(() {
      _isScanning = false;
      _statusMessage = null;
      _foundTicket = detectedTicket;
      _otherScanResults = others;
    });

    if (detectedTicket != null) {
      await _fetchApiDetails(detectedTicket);
    }
  }

  Future<void> _fetchApiDetails(FlightTicket ticket) async {
    setState(() {
      _isLoadingApi = true;
      _apiStatusMessage = null; // Clear old messages
    });

    final details = await FlightApiService.fetchDetails(
        ticket.carrier, ticket.flightNumber, ticket.flightDate);

    if (details != null) {
      // SUCCESS: API gave us data
      setState(() {
        _foundTicket?.apiDepTerminal = details.depTerminal;
        _foundTicket?.apiArrTerminal = details.arrTerminal;
        _foundTicket?.apiDepTimeUtc = details.depTimeUtc;
        _foundTicket?.apiArrTimeUtc = details.arrTimeUtc;
        _apiStatusMessage = null; // No error message needed
      });
    } else {
      // FAILURE (204 or Error): Put data in the status message variable
      setState(() {
        // <--- THIS IS WHERE WE PUT DATA IN IT
        _apiStatusMessage = "Flight status unavailable for this date.";
      });
    }

    setState(() => _isLoadingApi = false);
  }

  void _resetState(String message) {
    setState(() {
      _isScanning = false;
      _isLoadingApi = false;
      _statusMessage = message;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text("DocuScanner"),
        backgroundColor: Colors.indigo,
        foregroundColor: Colors.white,
      ),
      backgroundColor: Colors.grey[100],
      body: Padding(
        padding: const EdgeInsets.all(20.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildHeader(),
            const SizedBox(height: 20),
            ElevatedButton.icon(
              onPressed: _isScanning ? null : _pickAndScanFile,
              icon: _isScanning
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: Colors.white))
                  : const Icon(Icons.file_open),
              label:
                  Text(_isScanning ? "Processing..." : "Select Image or PDF"),
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.indigo,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 16),
                textStyle:
                    const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12)),
              ),
            ),
            const SizedBox(height: 20),
            if (_statusMessage != null)
              Container(
                padding: const EdgeInsets.all(12),
                margin: const EdgeInsets.only(bottom: 10),
                decoration: BoxDecoration(
                    color: Colors.blue[50],
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: Colors.blue.shade200)),
                child: Row(
                  children: [
                    const Icon(Icons.info_outline, color: Colors.blue),
                    const SizedBox(width: 10),
                    Expanded(
                        child: Text(_statusMessage!,
                            style: const TextStyle(color: Colors.blueAccent))),
                  ],
                ),
              ),
            if (_foundTicket != null && !_isScanning)
              _buildTicketCard(_foundTicket!),
            if (_otherScanResults.isNotEmpty && !_isScanning) ...[
              const SizedBox(height: 20),
              const Text("Raw Scan Data:",
                  style: TextStyle(
                      fontWeight: FontWeight.bold, color: Colors.grey)),
              const SizedBox(height: 10),
              Expanded(
                child: ListView.separated(
                  itemCount: _otherScanResults.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 10),
                  itemBuilder: (context, index) => Card(
                    elevation: 1,
                    color: Colors.white,
                    child: Padding(
                      padding: const EdgeInsets.all(12.0),
                      child: SelectableText(_otherScanResults[index],
                          style: const TextStyle(
                              fontSize: 12, color: Colors.grey)),
                    ),
                  ),
                ),
              ),
            ]
          ],
        ),
      ),
    );
  }

  /// Helper: Adds +5:30 to UTC and formats to "01 January 2025 3:35 PM"
  String _formatDateTimeIST(DateTime? utcTime) {
    if (utcTime == null) return "--";
    // Convert UTC to IST (Add 5h 30m)
    final istTime = utcTime.add(const Duration(hours: 5, minutes: 30));
    return DateFormat('dd MMMM yyyy h:mm a').format(istTime);
  }

  /// Helper: Converts "1" to "T1", "2" to "T2", or returns original if complex
  String _formatTerminal(String? term) {
    if (term == null) return "-";
    // If it's just a number, prefix with T. e.g. "1" -> "T1"
    if (RegExp(r'^\d+$').hasMatch(term)) {
      return "T$term";
    }
    return term; // Return as is (e.g. "T2B")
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
            color: Colors.indigo,
            child: Row(
              children: [
                const Icon(Icons.airplanemode_active, color: Colors.white),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        "Boarding Pass Found",
                        style: TextStyle(color: Colors.white70, fontSize: 12),
                      ),
                      Text(
                        "${ticket.carrier} ${ticket.flightNumber}",
                        style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.bold,
                            fontSize: 16),
                      ),
                    ],
                  ),
                ),
                if (_isLoadingApi)
                  const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: Colors.white))
                else
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                        color: Colors.white24,
                        borderRadius: BorderRadius.circular(4)),
                    child: Text(ticket.pnr,
                        style: const TextStyle(
                            color: Colors.white, fontWeight: FontWeight.bold)),
                  )
              ],
            ),
          ),

          // === API STATUS BAR (Visible only on error) ===
          if (_apiStatusMessage != null)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 16),
              color: Colors.orange.shade50,
              child: Row(
                children: [
                  Icon(Icons.info_outline,
                      size: 14, color: Colors.orange.shade800),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      _apiStatusMessage!,
                      style: TextStyle(
                          fontSize: 11, color: Colors.orange.shade800),
                    ),
                  ),
                ],
              ),
            ),

          Padding(
            padding: const EdgeInsets.all(20.0),
            child: Column(
              children: [
                // Route & Terminal Row
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    _buildAirportCode(ticket.from, "Origin",
                        _formatTerminal(ticket.apiDepTerminal)),
                    const Icon(Icons.arrow_forward, color: Colors.grey),
                    _buildAirportCode(ticket.to, "Destination",
                        _formatTerminal(ticket.apiArrTerminal)),
                  ],
                ),
                const SizedBox(height: 20),

                // === TIME & DATE LOGIC ===
                if (ticket.apiDepTimeUtc != null) ...[
                  // CASE A: API Success - Show Full Times
                  _buildDateTimeRow(
                      "Departure", _formatDateTimeIST(ticket.apiDepTimeUtc)),
                  const SizedBox(height: 12),
                  _buildDateTimeRow(
                      "Arrival", _formatDateTimeIST(ticket.apiArrTimeUtc)),
                ] else ...[
                  // CASE B: API Failed/Empty - Show Barcode Date
                  _buildDateTimeRow(
                    "Departure Date",
                    // Appends current year to make it look complete (e.g. "16 Mar 2026")
                    "${ticket.dateFormatted} ${DateTime.now().year}",
                  ),
                  const SizedBox(height: 4),
                  Align(
                    alignment: Alignment.centerRight,
                    child: Text(
                      "(Exact time not in barcode)",
                      style: TextStyle(
                          fontSize: 10,
                          color: Colors.grey.shade600,
                          fontStyle: FontStyle.italic),
                    ),
                  ),
                ],

                const Divider(height: 30),

                // Passenger Details
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                        child: _buildDetailItem(
                            "Passenger", ticket.passengerName)),
                  ],
                ),
                const SizedBox(height: 16),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                        child: _buildDetailItem("Class", ticket.seatClass)),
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

  Widget _buildDateTimeRow(String label, String value) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(label,
            style: const TextStyle(
                fontSize: 12, color: Colors.grey, fontWeight: FontWeight.bold)),
        Text(value,
            style: const TextStyle(
                fontSize: 14,
                color: Colors.indigo,
                fontWeight: FontWeight.w600)),
      ],
    );
  }

  Widget _buildAirportCode(String code, String label, String terminal) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Text(code,
            style: const TextStyle(
                fontSize: 28,
                fontWeight: FontWeight.w900,
                color: Colors.indigo)),
        if (terminal != "-")
          Container(
            margin: const EdgeInsets.only(top: 4),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            decoration: BoxDecoration(
                color: Colors.orange.shade100,
                borderRadius: BorderRadius.circular(4)),
            child: Text(terminal,
                style: TextStyle(
                    fontSize: 12,
                    color: Colors.orange.shade900,
                    fontWeight: FontWeight.bold)),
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
        Text(value,
            style: const TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.bold,
                color: Colors.black87)),
      ],
    );
  }

  Widget _buildHeader() {
    return Column(
      children: [
        const Icon(Icons.document_scanner_outlined,
            size: 64, color: Colors.indigo),
        const SizedBox(height: 10),
        if (_selectedFileName != null)
          Text("File: $_selectedFileName",
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
              overflow: TextOverflow.ellipsis),
      ],
    );
  }
}
