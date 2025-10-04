import 'package:flutter/material.dart' hide Intent;
import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/services.dart';
import 'package:blue_thermal_printer/blue_thermal_printer.dart';
import 'package:receive_intent/receive_intent.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:esc_pos_utils_plus/esc_pos_utils_plus.dart' as esc;

void main() {
  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return const MaterialApp(
      debugShowCheckedModeBanner: false,
      home: ThermalPrinterApp(),
    );
  }
}

class ThermalPrinterApp extends StatefulWidget {
  const ThermalPrinterApp({super.key});

  @override
  State<ThermalPrinterApp> createState() => _ThermalPrinterAppState();
}

class _ThermalPrinterAppState extends State<ThermalPrinterApp> {
  final printer = BlueThermalPrinter.instance;
  BluetoothDevice? _selectedDevice;
  String? _content;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await _initPrinter();
      await _handleIntent();
    });
  }

  // 🔧 Initialize printer connection or let user select one
  Future<void> _initPrinter() async {
    SharedPreferences prefs = await SharedPreferences.getInstance();
    String? mac = prefs.getString('printer_mac');

    if (mac != null) {
      List<BluetoothDevice> devices = await printer.getBondedDevices();
      for (var d in devices) {
        if (d.address == mac) {
          _selectedDevice = d;

          bool? connected = await printer.isConnected;
          if (connected != true) {
            try {
              await printer.connect(_selectedDevice!);
            } on PlatformException catch (e) {
              // ✅ Ignore harmless "already connected" errors
              if (e.code != 'connect_error' ||
                  (e.message?.contains('already connected') != true)) {
                rethrow;
              }
            }
          }

          // ✅ Print test slip after successful auto connect
          await _printSlip("** TEST PRINT **\nConnection Successful!\n");
          break;
        }
      }
    } else {
      // Ask user to select printer
      List<BluetoothDevice> devices = await printer.getBondedDevices();
      if (devices.isNotEmpty && context.mounted) {
        await showDialog(
          context: context,
          barrierDismissible: false,
          builder: (context) => AlertDialog(
            title: const Text('Select Thermal Printer'),
            content: SizedBox(
              height: 200,
              child: ListView.builder(
                itemCount: devices.length,
                itemBuilder: (context, i) {
                  return ListTile(
                    title: Text(devices[i].name ?? 'Unknown'),
                    subtitle: Text(devices[i].address ?? ''),
                    onTap: () async {
                      await printer.connect(devices[i]);
                      await prefs.setString('printer_mac', devices[i].address!);
                      setState(() => _selectedDevice = devices[i]);

                      await _printSlip("** TEST PRINT **\nPrinter Selected!\n");
                      if (context.mounted) Navigator.pop(context);
                    },
                  );
                },
              ),
            ),
          ),
        );
      }
    }
  }

  // 📩 Handle print intents
  Future<void> _handleIntent() async {
    final receivedIntent = await ReceiveIntent.getInitialIntent();
    if (receivedIntent?.data != null) {
      await _processIntent(receivedIntent!.data!);
    }

    ReceiveIntent.receivedIntentStream.listen((Intent? intent) async {
      if (intent?.data != null) {
        await _processIntent(intent!.data!);
      }
    });
  }

  // 🧾 Decode data from web and print
  Future<void> _processIntent(String data) async {
    try {
      final uri = Uri.parse(data);
      final slip = uri.queryParameters['data'];
      if (slip != null) {
        final decoded = utf8.decode(base64Decode(slip));
        setState(() => _content = decoded);
        await _printSlip(decoded);
      }
    } catch (e) {
      debugPrint("Error processing intent: $e");
    }
  }

  // 🖨️ ESC/POS printing
  Future<void> _printSlip(String text) async {
    if (_selectedDevice == null) return;

    bool? connected = await printer.isConnected;
    if (connected != true) {
      try {
        await printer.connect(_selectedDevice!);
      } on PlatformException catch (e) {
        if (e.code != 'connect_error' ||
            (e.message?.contains('already connected') != true)) {
          rethrow;
        }
      }
    }

    final profile = await esc.CapabilityProfile.load();
    final generator = esc.Generator(esc.PaperSize.mm58, profile);
    final bytes = <int>[];

    bytes.addAll(generator.text(
      text,
      styles: esc.PosStyles(
        align: esc.PosAlign.center,
        bold: true,
        height: esc.PosTextSize.size2,
        width: esc.PosTextSize.size2,
      ),
    ));
    bytes.addAll(generator.feed(1));
    bytes.addAll(generator.cut());

    // ✅ Convert to Uint8List
    await printer.writeBytes(Uint8List.fromList(bytes));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Thermal Print Receiver')),
      body: Center(
        child: _content == null
            ? const Text('Waiting for slip...')
            : Text(
                'Printed slip:\n$_content',
                textAlign: TextAlign.center,
              ),
      ),
    );
  }
}
