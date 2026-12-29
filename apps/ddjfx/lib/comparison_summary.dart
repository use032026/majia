import 'domain.dart';

/// Presentation groups shared by the comparison page and the PDF report.
class ComparisonSummary {
  ComparisonSummary(Iterable<SnapshotChange> fields) {
    for (final field in fields) {
      switch (field.kind) {
        case 'same':
          unchanged.add(field);
        case 'unavailable':
          unavailable.add(field);
        default:
          differences.add(field);
      }
    }
  }

  final differences = <SnapshotChange>[];
  final unchanged = <SnapshotChange>[];
  final unavailable = <SnapshotChange>[];
}
