import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:google_mlkit_barcode_scanning/google_mlkit_barcode_scanning.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pdfx/pdfx.dart';

// Import the parser we just created
import 'boarding_pass_parser.dart';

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
  String? _statusMessage;

  // We separate the found flight ticket from other raw codes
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
      _foundTicket = null; // Reset ticket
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
      final String extension = result.files.single.extension?.toLowerCase() ?? '';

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
      _processFoundBarcodes(barcodes);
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
      _processFoundBarcodes(allBarcodes);

    } catch (e, stack) {
      debugPrintStack(stackTrace: stack);
      _resetState("Failed to process PDF: $e");
    }
  }

  /// Unified Logic to process barcodes and look for the Boarding Pass
  void _processFoundBarcodes(List<Barcode> barcodes) {
    if (barcodes.isEmpty) {
      _resetState("No codes found.");
      return;
    }

    FlightTicket? detectedTicket;
    List<String> others = [];

    for (var code in barcodes) {
      final String rawValue = code.rawValue ?? "";

      // Try to parse every code as a boarding pass
      // If we haven't found one yet, keep looking
      if (detectedTicket == null) {
        detectedTicket = BoardingPassParser.parse(rawValue);
      }

      // Add to raw list for debugging/fallback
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
  }

  void _resetState(String message) {
    setState(() {
      _isScanning = false;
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
                  ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                  : const Icon(Icons.file_open),
              label: Text(_isScanning ? "Processing..." : "Select Image or PDF"),
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.indigo,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 16),
                textStyle: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
            ),
            const SizedBox(height: 20),

            // Status Message
            if (_statusMessage != null)
              Container(
                padding: const EdgeInsets.all(12),
                margin: const EdgeInsets.only(bottom: 10),
                decoration: BoxDecoration(
                  color: Colors.blue[50],
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: Colors.blue.shade200),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.info_outline, color: Colors.blue),
                    const SizedBox(width: 10),
                    Expanded(child: Text(_statusMessage!, style: const TextStyle(color: Colors.blueAccent))),
                  ],
                ),
              ),

            // === 1. Flight Ticket Card (Highlight) ===
            if (_foundTicket != null && !_isScanning)
              _buildTicketCard(_foundTicket!),

            // === 2. Raw Results (Below) ===
            if (_otherScanResults.isNotEmpty && !_isScanning) ...[
              const SizedBox(height: 20),
              const Text("Raw Scan Data:", style: TextStyle(fontWeight: FontWeight.bold, color: Colors.grey)),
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
                      child: SelectableText(
                        _otherScanResults[index],
                        style: const TextStyle(fontSize: 12, color: Colors.grey),
                      ),
                    ),
                  ),
                ),
              ),
            ] else if (!_isScanning && _foundTicket == null)
              Expanded(child: Center(child: Text("No results", style: TextStyle(color: Colors.grey[400])))),
          ],
        ),
      ),
    );
  }

  /// A beautiful UI Card to display the parsed flight details
  Widget _buildTicketCard(FlightTicket ticket) {
    return Card(
      elevation: 4,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          // === HEADER (Blue Section) ===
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
                      // DATE is shown here (Primary Location)
                      Text(
                        "${ticket.dateFormatted} • ${ticket.carrier} ${ticket.flightNumber}",
                        style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.bold,
                            fontSize: 16),
                      ),
                    ],
                  ),
                ),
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

          // === DETAILS (White Section) ===
          Padding(
            padding: const EdgeInsets.all(20.0),
            child: Column(
              children: [
                // Route Row (Origin -> Destination)
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    _buildAirportCode(ticket.from, "Origin"),
                    const Icon(Icons.arrow_forward, color: Colors.grey),
                    _buildAirportCode(ticket.to, "Destination"),
                  ],
                ),
                const Divider(height: 30),

                // Passenger Name Row (Removed Date from here)
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                        child: _buildDetailItem(
                            "Passenger", ticket.passengerName)),
                  ],
                ),
                const SizedBox(height: 16),

                // Class & Seat Row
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

  Widget _buildAirportCode(String code, String label) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Text(code, style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w900, color: Colors.indigo)),
        Text(label, style: const TextStyle(fontSize: 12, color: Colors.grey)),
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

  Widget _buildHeader() {
    return Column(
      children: [
        if (_selectedFileName != null)
          Text(
            "File: $_selectedFileName",
            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
            overflow: TextOverflow.ellipsis,
          ),
      ],
    );
  }
}