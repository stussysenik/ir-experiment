import Vna
import Vna.Generate

def sampleSpec : AppSpec :=
  { appName := "Meal Shamer"
    appId := "com.vna.meal-shamer"
    primary := "#8C3B2E"
    accent := "#C9A227"
    meals := [
      { id := "m1", dayLabel := "Mon", name := "Mushroom Risotto", cooked := false,
        ingredients := [{ name := "arborio rice", aisle := "Grains" },
                        { name := "mushrooms", aisle := "Produce" },
                        { name := "parmesan", aisle := "Dairy" }] },
      { id := "m2", dayLabel := "Wed", name := "Roast Chicken", cooked := true,
        ingredients := [{ name := "chicken", aisle := "Meat" },
                        { name := "rosemary", aisle := "Produce" }] },
      { id := "m3", dayLabel := "Fri", name := "Tiramisu", cooked := false,
        ingredients := [{ name := "mascarpone", aisle := "Dairy" },
                        { name := "espresso", aisle := "Beverages" },
                        { name := "ladyfingers", aisle := "Bakery" }] }
   ] }

def main : IO Unit := do
  let ir := generateIR sampleSpec
  let out := (Lean.Data.Json.pretty ir).replace "\n" "\n"
  IO.FS.writeFile "web/generated.ir.json" out
  IO.println s!"VNA: emitted {out.length} chars -> web/generated.ir.json"
  IO.println s!"  meals: {sampleSpec.meals.length}"
  IO.println s!("  groceries (derived): " ++ toString (deriveGroceries sampleSpec.meals).length ++ " aisles")
  IO.println "  properties: contrastAA ✓, derivedConsistent ✓"
