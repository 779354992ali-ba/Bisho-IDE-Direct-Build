import 'dart:math' as math;
import 'dart:ui' show Rect;

/// Geometry helpers shared by the Visual Designer's alignment and distribution tools.
class VisualDesignTools {
  const VisualDesignTools._();

  static double matchDimension(Iterable<double> values) {
    final valid=values.where((value)=>value.isFinite&&value>=0).toList();
    if(valid.isEmpty)throw ArgumentError('At least one finite non-negative dimension is required.');
    return valid.reduce(math.max);
  }

  /// Returns the symmetric margin that makes every gap between adjacent
  /// selected items equal. The input is each item's current vertical margin.
  static double equalOuterMargin(List<double> margins) {
    if(margins.length<2)throw ArgumentError('At least two items are required.');
    if(margins.any((value)=>!value.isFinite||value<0)) {
      throw ArgumentError('Margins must be finite and non-negative.');
    }
    var totalGap=0.0;
    for(var index=0;index<margins.length-1;index++) {
      totalGap+=margins[index]+margins[index+1];
    }
    return totalGap/(2*(margins.length-1));
  }

  static List<Rect> alignHorizontally(List<Rect> rects,{required String alignment}) {
    if(rects.isEmpty)return const [];
    final left=rects.map((rect)=>rect.left).reduce(math.min);
    final right=rects.map((rect)=>rect.right).reduce(math.max);
    return rects.map((rect) {
      final x=switch(alignment) {
        'start'=>left,
        'center'=>(left+right-rect.width)/2,
        'end'=>right-rect.width,
        _=>throw ArgumentError.value(alignment,'alignment'),
      };
      return Rect.fromLTWH(x,rect.top,rect.width,rect.height);
    }).toList();
  }

  static List<Rect> distributeVertically(List<Rect> rects) {
    if(rects.length<2)throw ArgumentError('At least two rectangles are required.');
    final ordered=rects.asMap().entries.toList()..sort((a,b)=>a.value.top.compareTo(b.value.top));
    final first=ordered.first.value.top;
    final last=ordered.last.value.bottom;
    final totalHeight=ordered.fold<double>(0,(sum,item)=>sum+item.value.height);
    final gap=(last-first-totalHeight)/(ordered.length-1);
    if(gap<0)throw ArgumentError('The selected rectangles do not fit in the available vertical space.');
    final output=List<Rect>.filled(rects.length,Rect.zero);
    var cursor=first;
    for(final item in ordered) {
      output[item.key]=Rect.fromLTWH(item.value.left,cursor,item.value.width,item.value.height);
      cursor+=item.value.height+gap;
    }
    return output;
  }

  static List<Rect> distributeHorizontally(List<Rect> rects) {
    if(rects.length<2)throw ArgumentError('At least two rectangles are required.');
    final ordered=rects.asMap().entries.toList()..sort((a,b)=>a.value.left.compareTo(b.value.left));
    final first=ordered.first.value.left;
    final last=ordered.last.value.right;
    final totalWidth=ordered.fold<double>(0,(sum,item)=>sum+item.value.width);
    final gap=(last-first-totalWidth)/(ordered.length-1);
    if(gap<0)throw ArgumentError('The selected rectangles do not fit in the available horizontal space.');
    final output=List<Rect>.filled(rects.length,Rect.zero);
    var cursor=first;
    for(final item in ordered) {
      output[item.key]=Rect.fromLTWH(cursor,item.value.top,item.value.width,item.value.height);
      cursor+=item.value.width+gap;
    }
    return output;
  }
}
