/// Presentation-only contract shared by the native live list and the offline
/// preview. No colors, messages, ETA thresholds or refresh rates come from it.
enum DepartureLayout { cards, board, lines }

enum DepartureTimeStyle { filled, ring, plain }

typedef DepartureStyle = ({
  int limit,
  DepartureLayout layout,
  DepartureTimeStyle times,
  double radius,
  double? timeRadius,
  double borderWidth,
});
