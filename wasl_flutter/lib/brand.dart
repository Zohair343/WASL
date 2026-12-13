// Brand data (same values as the original src/data/brand.json).
class Brand {
  const Brand();
  String get appName => 'WASL';
  String get appNameUrdu => 'وصل';
  String get avatarName => 'AARIZ';
  String get avatarNameUrdu => 'عارض';
  String get tagline => 'Real-time, two-way Pakistan Sign Language communication';
  String get institution => 'NED University of Engineering & Technology · Department of Computer Science & IT';
  String get project => 'Final Year Design Project (CT-499)';
  List<String> get team => const ['Zarina Iqbal Buriro', 'Muhammad Hamza Alam', 'Abdul Wahib Rao', 'Muhammad Zohair Shaikh'];
  String get supervisor => 'Miss Saadia Arshad';
  String get defaultEndpoint => '';
  int get timeoutMs => 15000;
}

const brand = Brand();
