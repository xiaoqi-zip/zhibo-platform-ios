import Foundation

struct Product: Codable, Identifiable, Hashable {
    var id: String
    var name: String
    var category: String
    var description: String
    var sellingPoints: [String]
    var price: Decimal
    var serviceArea: String
    var disclaimers: [String]
    var enabled: Bool
    var createdAt: Int64
    var updatedAt: Int64

    private enum CodingKeys: String, CodingKey {
        case id, name, category, description, sellingPoints, price, serviceArea, disclaimers, enabled, createdAt, updatedAt
    }

    init(
        id: String,
        name: String,
        category: String,
        description: String,
        sellingPoints: [String],
        price: Decimal,
        serviceArea: String,
        disclaimers: [String],
        enabled: Bool,
        createdAt: Int64,
        updatedAt: Int64
    ) {
        self.id = id
        self.name = name
        self.category = category
        self.description = description
        self.sellingPoints = sellingPoints
        self.price = price
        self.serviceArea = serviceArea
        self.disclaimers = disclaimers
        self.enabled = enabled
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeFlexibleString(forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        category = try container.decode(String.self, forKey: .category)
        description = try container.decode(String.self, forKey: .description)
        sellingPoints = try container.decodeStringArray(forKey: .sellingPoints)
        if let decimal = try? container.decode(Decimal.self, forKey: .price) {
            price = decimal
        } else if let text = try? container.decode(String.self, forKey: .price), let decimal = Decimal(string: text) {
            price = decimal
        } else {
            throw DecodingError.typeMismatch(
                Decimal.self,
                .init(codingPath: [CodingKeys.price], debugDescription: "价格必须是数字或数字字符串")
            )
        }
        if let area = try? container.decode(String.self, forKey: .serviceArea) {
            serviceArea = area
        } else if let areas = try? container.decode([String].self, forKey: .serviceArea) {
            serviceArea = areas.joined(separator: "、")
        } else {
            serviceArea = try container.decodeFlexibleString(forKey: .serviceArea)
        }
        disclaimers = try container.decodeStringArray(forKey: .disclaimers)
        enabled = try container.decode(Bool.self, forKey: .enabled)
        createdAt = try container.decodeMilliseconds(forKey: .createdAt)
        updatedAt = try container.decodeMilliseconds(forKey: .updatedAt)
    }
}

extension Product {
    static func new() -> Product {
        Product(
            id: "",
            name: "",
            category: "",
            description: "",
            sellingPoints: [],
            price: 0,
            serviceArea: "",
            disclaimers: [],
            enabled: true,
            createdAt: 0,
            updatedAt: 0
        )
    }
}
