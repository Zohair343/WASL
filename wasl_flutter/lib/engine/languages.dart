// Language capability registry (same data as the original app).
class InputLanguage {
  const InputLanguage(this.code, this.name, this.speech);
  final String code, name, speech;
}

class SignLanguage {
  const SignLanguage(this.code, this.name, this.short, this.region, this.pack, this.inputLanguages);
  final String code, name, short, region;
  final String? pack;
  final List<InputLanguage> inputLanguages;
}

const signLanguages = <SignLanguage>[
  SignLanguage('ase', 'American Sign Language', 'ASL', 'United States, Canada (English-speaking)', 'data/signs/ase-demo.json', [
    InputLanguage('en', 'English', 'en-US'),
  ]),
  SignLanguage('bfi', 'British Sign Language', 'BSL', 'United Kingdom', null, [InputLanguage('en', 'English', 'en-GB')]),
  SignLanguage('bzs', 'Brazilian Sign Language (Libras)', 'Libras', 'Brazil', null, [InputLanguage('pt', 'Portuguese', 'pt-BR')]),
  SignLanguage('fsl', 'French Sign Language', 'LSF', 'France', null, [InputLanguage('fr', 'French', 'fr-FR')]),
  SignLanguage('gsg', 'German Sign Language', 'DGS', 'Germany', null, [InputLanguage('de', 'German', 'de-DE')]),
  SignLanguage('ins', 'Indian Sign Language', 'ISL', 'India', null, [InputLanguage('en', 'English', 'en-IN'), InputLanguage('hi', 'Hindi', 'hi-IN')]),
];

SignLanguage getLanguage(String code) => signLanguages.firstWhere((l) => l.code == code, orElse: () => signLanguages.first);

class Capability {
  Capability(this.lang, this.dictionaryEntries, this.animation, this.translation, this.selectable);
  final SignLanguage lang;
  final int dictionaryEntries;
  final String animation; // 'none' | 'unverified-demo' | 'installed'
  final String? translation; // 'remote' | 'demo' | null
  final bool selectable;
}
