import 'package:path/path.dart' as p;

String normalizeWindowsPath(String path) =>
    p.windows.normalize(path).toLowerCase();

bool isBareAttachment(String path) => !path.contains(RegExp(r'[\\/:]'));

String attachmentBasename(String path) =>
    normalizeWindowsPath(path).split('\\').last;
