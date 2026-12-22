// From app/Tests: swiftc ../Cafe/{Hub,CoffeeProfile,CoffeeDraft}.swift CoffeeDraftTests.swift -o /tmp/cafe-draft && /tmp/cafe-draft
import Foundation

enum Lang { static var en = false; static var currency = "€" }
func L(_ fr: String, _ en: String) -> String { fr }

@main struct CoffeeDraftTests {
    static func main() {
        let data = ["name": " Café   Azul ", "roaster": "Test", "bag": "500", "price": "22,5",
                    "target_y": "40", "filter_ml": "250", "filter_g": "15", "roast": "2022-10-12",
                    "methods": "Filter,Latte,xyz", "acidity": "4", "body": "23", "sweetness": "1.5",
                    "roast_level": "light", "grind": "99", "stock": "0", "allow_duplicate": "true"]
        var draft = CoffeeDraft.imported(data)!
        let fields = draft.fields(estimate: 12.5)
        precondition(fields["name"] as? String == "Café   Azul")
        precondition(fields["price"] as? Double == 22.5 && fields["stock"] as? Double == 500)
        precondition(fields["target_y"] as? Double == 40 && fields["filter_ml"] as? Double == 250)
        precondition(fields["grind"] as? Double == 12.5 && fields["estimated"] as? Bool == true)
        precondition(fields["allow_duplicate"] == nil && fields["body"] == nil && fields["sweetness"] == nil)
        precondition(draft.coffee.methods == "Latte, Filter" && draft.hasRoast && draft.issue == nil)
        precondition(CoffeeDraft.imported(["source": "https://example.com", "roast": "2099-12-31"]) == nil)
        precondition(CoffeeDraft.imported(["roast": "2026-02-31"]) == nil)
        var match = Coffee(id: 12, name: "CAFE azul", bag: 500, stock: 12)
        precondition(draft.duplicate(in: [match])?.id == 12)
        match.stock = 0
        precondition(draft.duplicate(in: [match]) == nil)
        match.stock = 80
        match.archived = true
        precondition(draft.duplicate(in: [match]) == nil)
        match.archived = false
        match.bag = 250
        precondition(draft.duplicate(in: [match]) == nil)
        draft.coffee.notes = String(repeating: "é", count: 181)
        precondition(draft.issue != nil)
        draft.coffee.notes = nil
        draft.coffee.rest_max = 1e100
        precondition(draft.preview.rest_max == nil && draft.issue != nil)
        draft.coffee.rest_max = 12
        draft.coffee.rest_min = 14
        precondition(draft.issue != nil)
        var edit = CoffeeDraft(draft.coffee)
        edit.coffee.price = nil
        edit.coffee.roaster = nil
        let changed = edit.fields(estimate: 18)
        precondition(changed["price"] as? Double == 0 && changed["roaster"] as? String == "")
        precondition(changed["grind"] as? Double == 15)
        print("OK • reading, units, validation, duplicates, editing")
    }
}
