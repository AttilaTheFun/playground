import ShakerMaterials
import ShakerScene

public enum FurnitureLibrary {
    public static let assets: [ModelAsset] = [
        ModelAsset(
            "Furniture", "Chair", title: "Spindle lounge",
            defaultStyle: .init("cognac", "Cognac", "Chair()") { Chair() },
            alternatives: [
                .init("flax", "Flax", "Chair(timber: .oak, upholstery: .flax)") {
                    Chair(timber: .oak, upholstery: .flax)
                },
                .init("spruce", "Spruce", "Chair(upholstery: .spruce)") { Chair(upholstery: .spruce) },
            ]),
        ModelAsset(
            "Furniture", "Sofa", title: "Three-seat sofa",
            defaultStyle: .init("spruce", "Spruce", "Sofa()") { Sofa() },
            alternatives: [
                .init("flax", "Flax", "Sofa(fabric: .flax, timber: .oak)") { Sofa(fabric: .flax, timber: .oak) },
                .init("cognac", "Cognac", "Sofa(fabric: .cognac)") { Sofa(fabric: .cognac) },
            ]),
        ModelAsset(
            "Furniture", "CoffeeTable", title: "Reeded table",
            defaultStyle: .init("walnut", "Walnut", "CoffeeTable()") { CoffeeTable() },
            alternatives: [
                .init("oak", "Oak", "CoffeeTable(timber: .oak)") { CoffeeTable(timber: .oak) }
            ]),
        ModelAsset(
            "Furniture", "FloorLamp", title: "Lantern lamp",
            defaultStyle: .init("linen", "Linen", "FloorLamp()") { FloorLamp() }),
        ModelAsset(
            "Furniture", "Cushion", title: "Piped cushion",
            defaultStyle: .init("flax", "Flax", "Cushion()") { Cushion() },
            alternatives: [
                .init("turmeric", "Turmeric", "Cushion(.turmeric)") { Cushion(.turmeric) },
                .init("spruce", "Spruce", "Cushion(.spruce)") { Cushion(.spruce) },
            ]),
    ]
}
