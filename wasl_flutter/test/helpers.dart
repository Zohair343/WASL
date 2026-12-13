import 'dart:convert';
import 'dart:io';

import 'package:wasl/engine/signs/sign_library.dart';

Map<String, dynamic> readPack() => jsonDecode(File('assets/data/ase-demo.json').readAsStringSync()) as Map<String, dynamic>;

SignLibrary makeLibrary() => SignLibrary()..loadPack(readPack());
