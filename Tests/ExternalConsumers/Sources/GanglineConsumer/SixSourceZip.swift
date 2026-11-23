// Copyright (c) 2026 The Gangline project authors.
//
// Licensed under the Apache License, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// You may obtain a copy of the License at
//
//     http://www.apache.org/licenses/LICENSE-2.0
//
// Unless required by applicable law or agreed to in writing, software
// distributed under the License is distributed on an "AS IS" BASIS,
// WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
// See the License for the specific language governing permissions and
// limitations under the License.

import Gangline
import GanglineSequential

private typealias NodeLanes = SIMD8<Float>

private func radiativeHeatToFromSurface(
    skyTemperatureFourthPower: Float,
    airTemperatureFourthPower: Float,
    surfaceTemperature: NodeLanes,
    groundCoefficient: NodeLanes,
    skyCoefficient: NodeLanes,
    airCoefficient: NodeLanes
) -> NodeLanes {
    let squared = surfaceTemperature * surfaceTemperature
    let fourthPower = squared * squared
    let ground = groundCoefficient * (airTemperatureFourthPower - fourthPower)
    let sky = skyCoefficient * (skyTemperatureFourthPower - fourthPower)
    let air = airCoefficient * (airTemperatureFourthPower - fourthPower)
    return ground + air + sky
}

func checkSixSourceProductionComposition() {
    // Preserve the production port's gathered + five aligned SIMD sources and
    // named element-function spelling, independently of its storage/VJP adapters.
    let nodeTemperature = [NodeLanes](repeating: NodeLanes(repeating: -272.15), count: 4)
    let boundaryConditionNode = [2, 0]
    let groundCoefficient = [NodeLanes](repeating: NodeLanes(repeating: 2), count: 2)
    let skyCoefficient = [NodeLanes](repeating: NodeLanes(repeating: 3), count: 2)
    let airCoefficient = [NodeLanes](repeating: NodeLanes(repeating: 4), count: 2)
    let surfaceArea = [NodeLanes(repeating: 5), NodeLanes(repeating: 7)]
    let sunAndWindExposed = [NodeLanes(repeating: 1), NodeLanes(repeating: 0)]
    let exteriorTemperature = gather(Pull(from: nodeTemperature), shape: Shape(2)) { surface in
        Index(boundaryConditionNode[surface[0]] + 1)
    }
    let skyTemperatureFourthPower: Float = 16
    let airTemperatureFourthPower: Float = 81
    let surfaceRadiativeHeat = zip(
        exteriorTemperature,
        Pull(from: groundCoefficient),
        Pull(from: skyCoefficient),
        Pull(from: airCoefficient),
        Pull(from: surfaceArea),
        Pull(from: sunAndWindExposed)
    ).map { temperature, ground, sky, air, area, exposed in
        let coefficient = radiativeHeatToFromSurface(
            skyTemperatureFourthPower: skyTemperatureFourthPower,
            airTemperatureFourthPower: airTemperatureFourthPower,
            surfaceTemperature: temperature + 273.15,
            groundCoefficient: ground,
            skyCoefficient: sky,
            airCoefficient: air
        )
        return coefficient * (area * exposed)
    }
    precondition(Array(surfaceRadiativeHeat, using: .sequential()) == [NodeLanes(repeating: 2625), .zero])
}
