import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_mlkit_barcode_scanning/google_mlkit_barcode_scanning.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:intl/intl.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pdfx/pdfx.dart';

import 'app_theme.dart';
import 'boarding_pass_parser.dart';
import 'flight_api_service.dart';
import 'ocr_parser.dart';

void main() {
  runApp(MaterialApp(
    title: 'Flight Ticket Scanner',
    debugShowCheckedModeBanner: false,
    theme: appTheme,
    home: const FileScannerScreen(),
  ));
}

class FileScannerScreen extends StatefulWidget {
  const FileScannerScreen({super.key});

  @override
  State<FileScannerScreen> createState() => _FileScannerScreenState();
}

class _FileScannerScreenState extends State<FileScannerScreen> {
  // --- Resources ---
  final BarcodeScanner _barcodeScanner = BarcodeScanner(
    formats: [BarcodeFormat.all],
  );

  final TextRecognizer _textRecognizer = TextRecognizer();

  // --- State Variables ---
  bool _isScanning = false;
  bool _isLoadingApi = false;
  String? _statusMessage;
  String? _selectedFileName;

  // Data
  List<FlightTicket> _foundTickets = [];
  List<String> _otherScanResults = [];

  @override
  void dispose() {
    _barcodeScanner.close();
    _textRecognizer.close(); // Crucial: Close to prevent memory leaks
    super.dispose();
  }

  // ---------------------------------------------------------------------------
  // LOGIC SECTION
  // ---------------------------------------------------------------------------

  /// Entry point: Picks file and routes to Barcode or OCR processor
  Future<void> _pickAndScanFile({required bool useOcr}) async {
    _resetState(message: "Selecting file...");

    try {
      final FilePickerResult? result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['pdf', 'jpg', 'jpeg', 'png'],
      );

      if (result == null || result.files.single.path == null) {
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

      if (useOcr) {
        if (extension == 'pdf') {
          await _processPdfForOcr(filePath);
        } else {
          await _processImageForOcr(filePath);
        }
      } else {
        // Existing Barcode Flow
        if (extension == 'pdf') {
          await _processPdfFile(filePath);
        } else {
          await _processImageFile(filePath);
        }
      }
    } catch (e) {
      _resetState(message: "Error: ${e.toString()}");
    }
  }

  /// OCR: Handles direct images
  Future<void> _processImageForOcr(String path) async {
    setState(() => _statusMessage = "Extracting text...");
    try {
      final inputImage = InputImage.fromFilePath(path);
      final recognizedText = await _textRecognizer.processImage(inputImage);

      final ticket = OcrParser.parseFromText(recognizedText.text);
      await _handleOcrResult(ticket, recognizedText.text);
    } catch (e) {
      _resetState(message: "OCR failed: $e");
    }
  }

  /// OCR: Renders PDF pages to images and scans text
  Future<void> _processPdfForOcr(String path) async {
    setState(() => _statusMessage = "Reading PDF text...");
    PdfDocument? document;
    try {
      document = await PdfDocument.openFile(path);
      String fullPdfText = "";
      final tempDir = await getTemporaryDirectory();

      for (int i = 1; i <= document.pagesCount; i++) {
        if (!mounted) return;
        setState(() => _statusMessage = "Scanning page $i...");

        final page = await document.getPage(i);
        // Render at 2x scale (sufficient for text OCR)
        final pageImage =
            await page.render(width: page.width * 2, height: page.height * 2);
        await page.close();

        if (pageImage != null) {
          final tempFile = File('${tempDir.path}/ocr_page_$i.png');
          await tempFile.writeAsBytes(pageImage.bytes);

          final inputImage = InputImage.fromFilePath(tempFile.path);
          final recognizedText = await _textRecognizer.processImage(inputImage);
          fullPdfText += "${recognizedText.text}\n";

          await tempFile.delete();
        }
      }

      final ticket = OcrParser.parseFromText(fullPdfText);
      await _handleOcrResult(ticket, fullPdfText);
    } catch (e) {
      _resetState(message: "PDF OCR failed: $e");
    } finally {
      await document?.close();
    }
  }

  /// OCR: Updates UI without calling API
  Future<void> _handleOcrResult(FlightTicket? ticket, String rawText) async {
    if (!mounted) return;

    if (ticket == null) {
      setState(() {
        _isScanning = false;
        _statusMessage = "Could not identify flight details.";
        _otherScanResults = [rawText];
      });
      return;
    }

    setState(() {
      _isScanning = false;
      _statusMessage = null; // Success
      _foundTickets = [ticket];
      _otherScanResults = [rawText];
    });
  }

  void _copyToClipboard(String text) {
    Clipboard.setData(ClipboardData(text: text));
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
          content: Text("Copied to clipboard"), duration: Duration(seconds: 1)),
    );
  }

  /// Handles direct image files (JPG, PNG)
  Future<void> _processImageFile(String path) async {
    setState(() => _statusMessage = "Scanning image...");
    try {
      final inputImage = InputImage.fromFilePath(path);
      final barcodes = await _barcodeScanner.processImage(inputImage);
      await _processFoundBarcodes(barcodes);
    } catch (e) {
      debugPrint("Error: Image scan failed: $e");
      _resetState(message: "Failed to scan image: $e");
    }
  }

  /// Renders PDF pages to images for ML Kit processing
  Future<void> _processPdfFile(String path) async {
    setState(() => _statusMessage = "Opening PDF...");
    PdfDocument? document;

    try {
      document = await PdfDocument.openFile(path);
      final int pageCount = document.pagesCount;
      List<Barcode> allBarcodes = [];
      final tempDir = await getTemporaryDirectory();

      debugPrint("Logic: PDF opened with $pageCount pages.");

      for (int i = 1; i <= pageCount; i++) {
        if (!mounted) return;
        setState(() => _statusMessage = "Scanning page $i of $pageCount...");

        final page = await document.getPage(i);

        // Render at 5x scale for better barcode clarity
        final pageImage = await page.render(
          width: page.width * 5,
          height: page.height * 5,
          format: PdfPageImageFormat.png,
          backgroundColor: '#FFFFFF',
        );
        await page.close(); // Close page immediately to free memory

        if (pageImage != null) {
          // Write temp file for ML Kit
          final tempFile = File('${tempDir.path}/temp_scan_page_$i.png');
          await tempFile.writeAsBytes(pageImage.bytes);

          final inputImage = InputImage.fromFilePath(tempFile.path);
          final barcodes = await _barcodeScanner.processImage(inputImage);
          allBarcodes.addAll(barcodes);

          await tempFile.delete(); // Cleanup temp file
        }
      }

      await _processFoundBarcodes(allBarcodes);
    } catch (e, stack) {
      debugPrint("Error: PDF processing failed: $e");
      debugPrintStack(stackTrace: stack);
      _resetState(message: "Failed to process PDF: $e");
    } finally {
      // Ensure document is closed even if error occurs
      await document?.close();
    }
  }

  /// De-duplicates and filters valid boarding passes
  Future<void> _processFoundBarcodes(List<Barcode> barcodes) async {
    if (!mounted) return;

    if (barcodes.isEmpty) {
      _resetState(message: "No codes found.");
      return;
    }

    List<FlightTicket> validTickets = [];
    List<String> others = [];
    Set<String> uniqueFlightIds = {}; // Key: FlightNo_Date_Origin

    debugPrint("Logic: Analyzing ${barcodes.length} raw barcodes...");

    for (var code in barcodes) {
      final String rawValue = code.rawValue ?? "";

      // Try parsing as Flight Ticket
      FlightTicket? ticket = BoardingPassParser.parse(rawValue);

      if (ticket != null) {
        // Create unique key to prevent duplicate scans of the same ticket
        String uniqueKey =
            "${ticket.carrier}${ticket.flightNumber}_${ticket.dateFormatted}_${ticket.from}";

        if (!uniqueFlightIds.contains(uniqueKey)) {
          uniqueFlightIds.add(uniqueKey);
          validTickets.add(ticket);
          debugPrint("Logic: Found valid ticket -> $uniqueKey");
        } else {
          debugPrint("Logic: Skipped duplicate -> $uniqueKey");
        }
      }

      if (rawValue.isNotEmpty) {
        others.add("[${code.format.name}] $rawValue");
      }
    }

    setState(() {
      _isScanning = false;
      _statusMessage =
          validTickets.isEmpty ? "No valid boarding pass data found." : null;
      _foundTickets = validTickets;
      _otherScanResults = others;
    });

    if (validTickets.isNotEmpty) {
      debugPrint(
          "Logic: Fetching API details for ${validTickets.length} tickets...");
      await _fetchApiDetailsForList(validTickets);
    }
  }

  /// Sequential API fetch with 1.2s delay to respect Rate Limits
  Future<void> _fetchApiDetailsForList(List<FlightTicket> tickets) async {
    setState(() => _isLoadingApi = true);

    for (int i = 0; i < tickets.length; i++) {
      if (!mounted) return;

      // Rate Limiting: Wait 1.2s between calls (excluding the first one)
      if (i > 0) {
        debugPrint("API: Throttling request... waiting 1.2s");
        await Future.delayed(const Duration(milliseconds: 1200));
      }

      var ticket = tickets[i];

      final details = await FlightApiService.fetchDetails(
        ticket.carrier,
        ticket.flightNumber,
        ticket.flightDate,
      );

      if (mounted) {
        setState(() {
          if (details != null) {
            ticket.apiDepTerminal = details.depTerminal;
            ticket.apiArrTerminal = details.arrTerminal;
            ticket.apiDepTimeUtc = details.depTimeUtc;
            ticket.apiArrTimeUtc = details.arrTimeUtc;
            ticket.apiStatus = null; // Clear error if success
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
      appBar: AppBar(title: const Text("Flight Ticket Scanner")),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(20.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildHeader(),
            const SizedBox(height: 20),
            _buildScanButtons(),
            const SizedBox(height: 20),

            // Status Messages
            if (_statusMessage != null)
              _buildInfoBox(_statusMessage!, AppColors.info),

            // Results List
            if (_foundTickets.isNotEmpty && !_isScanning) ...[
              const SizedBox(height: 10),
              for (var ticket in _foundTickets) ...[
                _buildTicketCard(ticket),
                const SizedBox(height: 20),
              ]
            ],

            // Raw Data Debug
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
        const Icon(Icons.document_scanner_outlined,
            size: 64, color: AppColors.contentPrimary),
        const SizedBox(height: 10),
        if (_selectedFileName != null)
          Text(
            "File: $_selectedFileName",
            style: const TextStyle(
                fontWeight: FontWeight.bold,
                fontSize: 14,
                color: AppColors.contentSecondary),
            overflow: TextOverflow.ellipsis,
          ),
      ],
    );
  }

  Widget _buildScanButtons() {
    return Column(
      children: [
        // Primary Barcode Button
        _buildStyledButton(
          label: "Scan Barcode",
          subLabel: "Best for high-quality PDFs",
          icon: Icons.qr_code_scanner,
          onPressed: () => _pickAndScanFile(useOcr: false),
          color: AppColors.info,
        ),
        const SizedBox(height: 16),
        // Secondary OCR Button
        _buildStyledButton(
          label: "Extract via OCR",
          subLabel: "Best for blurry images/photos",
          icon: Icons.text_snippet_outlined,
          onPressed: () => _pickAndScanFile(useOcr: true),
          color: AppColors.positive,
        ),
      ],
    );
  }

  Widget _buildStyledButton({
    required String label,
    required String subLabel,
    required IconData icon,
    required VoidCallback onPressed,
    required Color color,
  }) {
    return SizedBox(
      width: double.infinity,
      child: ElevatedButton(
        onPressed: _isScanning ? null : onPressed,
        style: ElevatedButton.styleFrom(
          backgroundColor: color.withOpacity(0.15),
          foregroundColor: color,
          side: BorderSide(color: color.withOpacity(0.5)),
          padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 20),
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
        child: Row(
          children: [
            Icon(icon, size: 28),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label,
                      style: const TextStyle(
                          fontSize: 16, fontWeight: FontWeight.bold)),
                  Text(subLabel,
                      style: const TextStyle(
                          fontSize: 12, color: AppColors.contentSecondary)),
                ],
              ),
            ),
            if (_isScanning)
              const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2))
            else
              const Icon(Icons.chevron_right, size: 20),
          ],
        ),
      ),
    );
  }

  Widget _buildInfoBox(String text, Color color) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color.withOpacity(0.1),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withOpacity(0.3)),
      ),
      child: Row(
        children: [
          Icon(Icons.info_outline, color: color),
          const SizedBox(width: 10),
          Expanded(child: Text(text, style: TextStyle(color: color))),
        ],
      ),
    );
  }

  Widget _buildTicketCard(FlightTicket ticket) {
    return Card(
      // Using AppTheme defaults
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          // Card Header
          Container(
            padding: const EdgeInsets.all(16),
            color: AppColors.surfaceSecondary,
            // Header matches card but maybe slightly lighter/darker logic if needed
            child: Row(
              children: [
                const Icon(Icons.airplanemode_active,
                    color: AppColors.contentPrimary),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _foundTickets.length > 1
                            ? "Flight Leg"
                            : "Boarding Pass Found",
                        style: const TextStyle(
                            color: AppColors.contentSecondary, fontSize: 12),
                      ),
                      Text(
                        "${ticket.carrier} ${ticket.flightNumber}",
                        style: const TextStyle(
                            color: AppColors.contentPrimary,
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
                      color: AppColors.surfacePrimary, // Darker pill
                      borderRadius: BorderRadius.circular(4)),
                  child: Text(ticket.pnr,
                      style: const TextStyle(
                          color: AppColors.positive,
                          fontWeight: FontWeight.bold)),
                )
              ],
            ),
          ),

          // API Status Bar
          if (ticket.apiStatus != null)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 16),
              color: AppColors.warning.withOpacity(0.1),
              child: Row(
                children: [
                  const Icon(Icons.warning_amber_rounded,
                      size: 14, color: AppColors.warning),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(ticket.apiStatus!,
                        style: const TextStyle(
                            fontSize: 11, color: AppColors.warning)),
                  ),
                ],
              ),
            ),

          // Card Body
          Padding(
            padding: const EdgeInsets.all(20.0),
            child: Column(
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    _buildAirportCode(ticket.from, "Origin",
                        _formatTerminal(ticket.apiDepTerminal)),
                    const Icon(Icons.arrow_forward,
                        color: AppColors.contentSecondary),
                    _buildAirportCode(ticket.to, "Destination",
                        _formatTerminal(ticket.apiArrTerminal)),
                  ],
                ),
                const SizedBox(height: 20),

                // Times
                if (ticket.apiDepTimeUtc != null) ...[
                  _buildDateTimeRow(
                      "Departure", _formatDateTimeIST(ticket.apiDepTimeUtc)),
                  const SizedBox(height: 12),
                  _buildDateTimeRow(
                      "Arrival", _formatDateTimeIST(ticket.apiArrTimeUtc)),
                ] else ...[
                  _buildDateTimeRow("Departure Date",
                      "${ticket.dateFormatted} ${DateTime.now().year}"),
                  const SizedBox(height: 4),
                  const Align(
                    alignment: Alignment.centerRight,
                    child: Text("(Exact time not in barcode)",
                        style: TextStyle(
                            fontSize: 10,
                            color: AppColors.contentSecondary,
                            fontStyle: FontStyle.italic)),
                  ),
                ],

                const Divider(height: 30, color: AppColors.borderDefault),

                // Details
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

  Widget _buildRawDataSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 20),
        const Text(
          "Raw Scan Data:",
          style: TextStyle(
            fontWeight: FontWeight.bold,
            color: AppColors.contentSecondary,
          ),
        ),
        const SizedBox(height: 10),
        ListView.separated(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          itemCount: _otherScanResults.length,
          separatorBuilder: (_, __) => const SizedBox(height: 10),
          itemBuilder: (context, index) {
            final String currentLine = _otherScanResults[index];

            return Card(
              elevation: 0,
              color: AppColors.surfaceSecondary,
              child: Padding(
                padding: const EdgeInsets.all(8.0),
                child: Row(
                  // Aligns the copy button to the top of the card
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.only(left: 8.0, top: 8.0),
                        child: SelectableText(
                          currentLine,
                          style: const TextStyle(
                            fontSize: 12,
                            color: AppColors.contentSecondary,
                          ),
                        ),
                      ),
                    ),
                    // --- TOP-RIGHT ALIGNED COPY BUTTON ---
                    IconButton(
                      icon: const Icon(Icons.copy,
                          size: 16, color: AppColors.contentSecondary),
                      onPressed: () => _copyToClipboard(currentLine),
                      tooltip: 'Copy this line',
                      visualDensity: VisualDensity.compact,
                      alignment: Alignment
                          .topRight, // Ensures icon is tucked into the corner
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ],
    );
  }

  // --- Helpers ---

  Widget _buildDateTimeRow(String label, String value) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(label,
            style: const TextStyle(
                fontSize: 12,
                color: AppColors.contentSecondary,
                fontWeight: FontWeight.bold)),
        Text(value,
            style: const TextStyle(
                fontSize: 14,
                color: AppColors.info,
                fontWeight: FontWeight.w600)),
      ],
    );
  }

  Widget _buildAirportCode(String code, String label, String terminal) {
    return Column(
      children: [
        Text(code,
            style: const TextStyle(
                fontSize: 28,
                fontWeight: FontWeight.w900,
                color: AppColors.contentPrimary)),
        if (terminal != "-")
          Container(
            margin: const EdgeInsets.only(top: 4),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            decoration: BoxDecoration(
                color: AppColors.info.withOpacity(0.2),
                borderRadius: BorderRadius.circular(4)),
            child: Text(terminal,
                style: const TextStyle(
                    fontSize: 12,
                    color: AppColors.info,
                    fontWeight: FontWeight.bold)),
          ),
        const SizedBox(height: 4),
        Text(label,
            style: const TextStyle(
                fontSize: 10, color: AppColors.contentSecondary)),
      ],
    );
  }

  Widget _buildDetailItem(String label, String value) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label,
            style: const TextStyle(
                fontSize: 12, color: AppColors.contentSecondary)),
        const SizedBox(height: 4),
        Text(value,
            style: const TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.bold,
                color: AppColors.contentPrimary)),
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
