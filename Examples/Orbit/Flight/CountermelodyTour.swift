/// A fresh Flight and one controller sample per tick. This recording uses
/// the expert entry event and ordinary controls through the second dawn.
extension FlightTour {
    static let countermelody: [FlightInput] = {
        let runs: [(Int, FlightInput)] = [
            // Charge the spring and lean left into the landing ring.
            (1, .init(countermelody: true)), (90, .init(action: true)), (1, .init()),
            (60, .init(move: [-1, 0])), (345, .init()),
            // Cross to Frost. Skate, Anchor and release on each plate.
            (1, .init(jump: true)), (236, .init()), (72, .init(move: [-0.03, 1])),
            (28, .init(move: [0.92, 0.4])), (50, .init(move: [0.98, 0.19])),
            (10, .init(move: [1, -0.03])), (101, .init(action: true)), (1, .init()),
            (131, .init(move: [-0.89, -0.45])), (101, .init(action: true)), (1, .init()),
            (105, .init(move: [0.6, -0.8])), (23, .init(move: [0.41, -0.91])),
            (101, .init(action: true)), (236, .init()),
            // Pull the pearls from opposite shores.
            (1, .init(jump: true)), (234, .init()), (93, .init(move: [0.18, 0.98])),
            (7, .init(move: [-0.03, 1])), (23, .init(move: [-0.97, 0.24])),
            (29, .init(move: [-1, 0.03])), (20, .init()), (115, .init(action: true)), (10, .init()),
            (89, .init(move: [-0.14, 0.99])), (20, .init()), (111, .init(action: true)),
            (245, .init()),
            // Follow the arch to the broken strip and swing across.
            (1, .init(jump: true)), (222, .init()), (38, .init(move: [0, 1])), (120, .init()),
            (98, .init(move: [0.95, 0.3])), (11, .init()), (1, .init(action: true)), (175, .init()),
            (87, .init(move: [-0.2, 0.98])), (62, .init(action: true)), (146, .init()),
            (46, .init(move: [-0.02, 1])), (8, .init()), (1, .init(jump: true)), (128, .init()),
            (165, .init(move: [0.22, -0.98])), (49, .init(move: [0.42, -0.91])), (235, .init()),
            // Catch both crests and jump on the returning wave.
            (1, .init(jump: true)), (240, .init()), (88, .init(move: [-0.06, 1])),
            (2, .init(move: [-0.27, 0.96])), (46, .init(move: [-0.96, 0.27])),
            (20, .init(move: [-1, 0.06])), (12, .init()), (1, .init(action: true)), (1, .init()),
            (123, .init(move: [1, -0.03])), (117, .init()), (17, .init(move: [0.41, 0.91])),
            (12, .init()), (1, .init(action: true)), (1, .init()), (71, .init(move: [0.25, -0.97])),
            (84, .init()), (1, .init(jump: true)),
            // Pass the first ring, repel outwards and bring the chord home.
            (188, .init()), (79, .init(action: true)), (276, .init()),
            (126, .init(move: [-0.92, 0.38])), (140, .init(move: [-0.98, 0.18])), (620, .init()),
        ]
        return runs.flatMap { Array(repeating: $0.1, count: $0.0) }
    }()
}
