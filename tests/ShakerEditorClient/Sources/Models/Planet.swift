import ShakerEditor

@Editable
public struct Planet: Equatable {
    @Editable(value: 9.81, range: 0...100) public var gravity: Float
    @Editable(value: true) public var enabled: Bool
}
