# Barcode & QR Code Scanner App

A professional Flutter app that scans barcodes and QR codes from images and PDF files.

## Features

- ✅ Scan from gallery images
- ✅ Scan from file manager (images & PDFs)
- ✅ Support for multiple barcode types (QR, EAN, UPC, Code128, etc.)
- ✅ PDF support with multi-page scanning
- ✅ Copy results to clipboard
- ✅ Clean, modern UI
- ✅ Works on both Android & iOS

## Installation

1. **Clean previous builds (if upgrading):**
   ```bash
   flutter clean
   ```

2. **Install dependencies:**
   ```bash
   flutter pub get
   ```

3. **For iOS, install pods:**
   ```bash
   cd ios
   pod install
   cd ..
   ```

4. **Run the app:**
   ```bash
   flutter run
   ```

## Supported Formats

### Barcode Types
- QR Code
- EAN-8, EAN-13
- UPC-A, UPC-E
- Code 39, Code 93, Code 128
- Codabar
- ITF
- Data Matrix
- PDF417
- Aztec

### File Types
- **Images:** JPG, JPEG, PNG, WEBP, GIF, BMP
- **Documents:** PDF (all pages)

## Project Structure

```
lib/
├── main.dart                    # App entry point
├── models/
│   └── scan_result.dart        # Data model for scan results
├── screens/
│   ├── home_screen.dart        # Main screen with file selection
│   └── result_screen.dart      # Display scan results
└── services/
    └── barcode_service.dart    # Core scanning logic
```

## Key Dependencies

- `mobile_scanner` - Barcode/QR code detection
- `pdf_render` - PDF page rendering
- `image_picker` - Gallery image selection
- `file_picker` - File system access
- `image` - Image processing

## Platform-Specific Setup

### Android
- Minimum SDK: 21 (Android 5.0)
- Target SDK: 34 (Android 14)
- Permissions configured in `AndroidManifest.xml`

### iOS
- Minimum iOS: 12.0
- Permissions configured in `Info.plist`
- Photo library and camera access required

## Usage

1. Launch the app
2. Choose one of three options:
    - Pick Image from Gallery
    - Pick Image from Files
    - Pick PDF File
3. Select your file
4. View scanned results
5. Tap copy icon to copy any result

## Testing

Test with various barcode types:
- QR codes from websites
- Product barcodes (EAN/UPC)
- Multi-page PDF documents
- Different image formats

## Build for Production

### Android
```bash
flutter build apk --release
# or
flutter build appbundle --release
```

### iOS
```bash
flutter build ios --release
```

## Troubleshooting

**No barcodes detected:**
- Ensure image quality is good
- Try higher resolution images
- Check barcode is clearly visible

**PDF scanning slow:**
- Large PDFs may take time
- Processing indicator shows progress

**Permission issues:**
- Grant storage/photo permissions
- Check platform-specific settings

## License

This project is open source and available for modification and distribution.