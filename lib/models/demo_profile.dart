class DemoProfile {
  const DemoProfile(this.id, this.name);
  final String id;
  final String name;
}

const demoProfiles = [
  DemoProfile('demo-a', 'Demo User A'),
  DemoProfile('demo-b', 'Demo User B'),
];

DemoProfile? profileById(String? id) {
  for (final p in demoProfiles) {
    if (p.id == id) return p;
  }
  return null;
}
