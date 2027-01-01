public func Backflip(_ t: Float, _ axis: Float) -> Float {
    if axis == 0 { return t * t * (3 - 2 * t) }
    if axis == 3 { return 4 * t * (1 - t) }
    return 0
}
