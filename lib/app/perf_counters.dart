/// Plain integer counters (an increment is ~1 ns, safe in profile/release)
/// read by the profiling integration test to attribute frames to causes.
class PerfCounters {
  static int feedEmits = 0;
  static int listBuilds = 0;
  static int rowBuilds = 0;
  static int connectionEmits = 0;
  static int alertEmits = 0;

  static Map<String, int> snapshot() => {
    'feedEmits': feedEmits,
    'listBuilds': listBuilds,
    'rowBuilds': rowBuilds,
    'connectionEmits': connectionEmits,
    'alertEmits': alertEmits,
  };

  static void reset() =>
      feedEmits = listBuilds = rowBuilds = connectionEmits = alertEmits = 0;
}
