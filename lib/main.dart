import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:google_mlkit_barcode_scanning/google_mlkit_barcode_scanning.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pdfx/pdfx.dart';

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
  // FIX: In v0.13.0, pass 'formats' directly to the constructor.
  // We explicitly ask for 'all' formats to ensure 1D barcodes are included.
  final BarcodeScanner _barcodeScanner = BarcodeScanner(
    formats: [BarcodeFormat.all],
  );

  bool _isScanning = false;
  String? _statusMessage;
  List<String> _scanResults = [];
  String? _selectedFileName;

  @override
  void dispose() {
    _barcodeScanner.close();
    super.dispose();
  }

  Future<void> _pickAndScanFile() async {
    setState(() {
      _isScanning = true;
      _scanResults = [];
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
      _displayResults(barcodes);
    } catch (e) {
      _resetState("Failed to scan image: $e");
    }
  }

  Future<void> _processPdfFile(String path) async {
    setState(() => _statusMessage = "Opening PDF...");

    try {
      final document = await PdfDocument.openFile(path);
      final int pageCount = document.pagesCount;
      List<String> allFoundCodes = [];

      final tempDir = await getTemporaryDirectory();

      for (int i = 1; i <= pageCount; i++) {
        setState(() => _statusMessage = "Scanning page $i of $pageCount...");

        final page = await document.getPage(i);

        // FIX: Keep these as 'double'. Do not convert to 'int'.
        // Scale 5.0 ensures high resolution for barcode lines.
        final double targetWidth = page.width * 5;
        final double targetHeight = page.height * 5;

        final pageImage = await page.render(
          width: targetWidth,
          height: targetHeight,
          format: PdfPageImageFormat.png,
          // FIX: Force white background.
          // Transparent backgrounds make barcodes unreadable (black-on-black).
          backgroundColor: '#FFFFFF',
        );

        await page.close();

        if (pageImage != null) {
          final tempFile = File('${tempDir.path}/temp_scan_page_$i.png');
          await tempFile.writeAsBytes(pageImage.bytes);

          final inputImage = InputImage.fromFilePath(tempFile.path);
          final barcodes = await _barcodeScanner.processImage(inputImage);

          for (var code in barcodes) {
            if (code.rawValue != null) {
              allFoundCodes.add(
                  "Pg $i: [${code.format.name}] ${code.rawValue}");
            }
          }

          // Cleanup temp file immediately
          await tempFile.delete();
        }
      }

      await document.close();

      if (allFoundCodes.isEmpty) {
        _resetState("No codes found in PDF.");
      } else {
        setState(() {
          _isScanning = false;
          _statusMessage = null;
          _scanResults = allFoundCodes;
        });
      }
    } catch (e, stack) {
      debugPrintStack(stackTrace: stack);
      _resetState("Failed to process PDF: $e");
    }
  }

  void _displayResults(List<Barcode> barcodes) {
    if (barcodes.isEmpty) {
      _resetState("No codes found in this file.");
      return;
    }

    // Sort to show Barcodes first
    barcodes.sort((a, b) => a.format.name.compareTo(b.format.name));

    final List<String> codes = barcodes
        .map((e) => "[${e.format.name}] ${e.rawValue ?? 'Unknown Data'}")
        .toList();

    setState(() {
      _isScanning = false;
      _statusMessage = null;
      _scanResults = codes;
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
                decoration: BoxDecoration(
                  color: Colors.blue[50],
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: Colors.blue.shade200),
                ),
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
            const SizedBox(height: 10),
            Expanded(
              child: _scanResults.isEmpty && !_isScanning
                  ? Center(
                  child: Text("No results yet",
                      style: TextStyle(color: Colors.grey[400])))
                  : ListView.separated(
                itemCount: _scanResults.length,
                separatorBuilder: (_, __) => const SizedBox(height: 10),
                itemBuilder: (context, index) {
                  return Card(
                    elevation: 2,
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10)),
                    child: ListTile(
                      leading:
                      const Icon(Icons.qr_code_2, color: Colors.indigo),
                      title: SelectableText(
                        _scanResults[index],
                        style:
                        const TextStyle(fontWeight: FontWeight.w500),
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHeader() {
    return Column(
      children: [
        const Icon(Icons.document_scanner_outlined,
            size: 64, color: Colors.indigo),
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
}