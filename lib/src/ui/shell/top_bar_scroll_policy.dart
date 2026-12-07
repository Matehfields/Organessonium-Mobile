double? directUserScrollDelta({
  required bool hasDragDetails,
  required double? delta,
  bool isPointerScroll = false,
}) {
  if ((!hasDragDetails && !isPointerScroll) || delta == null || delta == 0) {
    return null;
  }
  return delta;
}

bool shouldCaptureRefreshPull({
  required bool eligible,
  required bool alreadyCaptured,
  required bool atTop,
  required double scrollDelta,
}) {
  if (alreadyCaptured) {
    return true;
  }
  return eligible && atTop && scrollDelta < 0;
}

bool canStartRefreshPull({
  required bool isDirectUserDrag,
  required bool atTop,
  required bool outOfRange,
  required bool refreshRunning,
}) {
  return isDirectUserDrag && atTop && !outOfRange && !refreshRunning;
}

enum VerticalScrollEdge {
  top,
  content,
  bottom,
  topOverscroll,
  bottomOverscroll,
}

VerticalScrollEdge classifyVerticalScrollEdge({
  required double pixels,
  required double minScrollExtent,
  required double maxScrollExtent,
  double tolerance = 1,
}) {
  if (pixels < minScrollExtent - tolerance) {
    return VerticalScrollEdge.topOverscroll;
  }
  if (pixels > maxScrollExtent + tolerance) {
    return VerticalScrollEdge.bottomOverscroll;
  }
  if (pixels <= minScrollExtent + tolerance) {
    return VerticalScrollEdge.top;
  }
  if (pixels >= maxScrollExtent - tolerance) {
    return VerticalScrollEdge.bottom;
  }
  return VerticalScrollEdge.content;
}

double nextTopBarHiddenOffset({
  required double currentOffset,
  required double scrollDelta,
  required double maxExtent,
  required bool isDirectUserDrag,
  required bool pinned,
}) {
  if (!isDirectUserDrag || pinned || maxExtent <= 0) {
    return currentOffset.clamp(0.0, maxExtent).toDouble();
  }
  return (currentOffset + scrollDelta).clamp(0.0, maxExtent).toDouble();
}
