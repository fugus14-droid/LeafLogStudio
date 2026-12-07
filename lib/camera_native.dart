import 'package:flutter/widgets.dart';
import 'package:image_picker/image_picker.dart';

Future<XFile?> capturePhoto(BuildContext context) =>
    ImagePicker().pickImage(source: ImageSource.camera);
