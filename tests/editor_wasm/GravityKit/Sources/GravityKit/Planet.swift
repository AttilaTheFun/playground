import ShakerEditor

@Editable public struct Planet {
    @Editable(value: 9.81, range: 0...20) public var gravity: Double
}
