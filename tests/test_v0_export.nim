## Unit tests for Multitarget Vercel v0 Exporters (pure C & JS backend).

import std/[unittest, json, strutils]
import ir/[types, parse]
import gen/emitter

suite "v0 exporter — React TSX, HTML, and Nim code":
  test "export IR reference app to React Next.js TSX":
    let fixture = """{
      "irVersion": "0.1",
      "meta": { "name": "V0 Export Test", "id": "v0-export" },
      "theme": {
        "palette": { "bg": "#FFF", "surface": "#F7F7F5", "primary": "#2EAADC", "accent": "#0F7B6C", "text": "#37352F", "muted": "#787774" },
        "typography": { "titleFont": "sans-serif", "bodyFont": "sans-serif", "scale": 1.0 },
        "shape": { "radius": "6px", "borderWidth": "1px" },
        "motion": { "transition": "150ms ease", "confetti": false },
        "voice": { "default": "V0 Export Test" }
      },
      "state": { "count": 0 },
      "derived": {},
      "intents": {},
      "screens": [{
        "id": "main",
        "root": {
          "id": "s1",
          "type": "stack",
          "direction": "vertical",
          "gap": "16px",
          "align": "stretch",
          "children": [
            { "id": "t1", "type": "text", "variant": "title", "value": "Dashboard" },
            { "id": "b1", "type": "button", "label": "Add Item", "onTap": [] }
          ]
        }
      }],
      "entry": "main"
    }"""
    let irNode = parseJson(fixture)
    let ir = parseIR(irNode)
    check ir.metaName == "V0 Export Test"

    let tsx = exportToReactComponent(ir)
    check tsx.contains("\"use client\";")
    check tsx.contains("export default function v0_exportApp()")
    check tsx.contains("<h1 className=")
    check tsx.contains("Dashboard")

    let html = exportToHtmlStandalone(ir)
    check html.contains("<!DOCTYPE html>")
    check html.contains("V0 Export Test")
    check html.contains("id=\"app-root\"")

    let nimCode = exportToNimCode(ir)
    check nimCode.contains("proc buildv0_exportApp*(): IR =")
    check nimCode.contains("result.metaName = \"V0 Export Test\"")

  test "exportTo is byte-identical to the per-target procs (consolidation changed nothing)":
    let fixture = """{
      "irVersion": "0.1",
      "meta": { "name": "V0 Export Test", "id": "v0-export" },
      "theme": { "palette": { "bg": "#FFF", "surface": "#F7F7F5", "primary": "#2EAADC",
        "accent": "#0F7B6C", "text": "#37352F", "muted": "#787774" },
        "typography": { "titleFont": "sans-serif", "bodyFont": "sans-serif", "scale": 1.0 },
        "shape": { "radius": "6px", "borderWidth": "1px" },
        "motion": { "transition": "150ms ease", "confetti": false },
        "voice": { "default": "V0 Export Test" } },
      "state": { "count": 0 }, "derived": {}, "intents": {},
      "screens": [{ "id": "main", "root": { "id": "s1", "type": "stack",
        "direction": "vertical", "gap": "16px", "align": "stretch",
        "children": [
          { "id": "t1", "type": "text", "variant": "title", "value": "Dashboard" },
          { "id": "b1", "type": "button", "label": "Add Item", "onTap": [] }] } }],
      "entry": "main"
    }"""
    let ir = parseIR(parseJson(fixture))
    check exportTo(ir, tbReact) == exportToReactComponent(ir)
    check exportTo(ir, tbHtml) == exportToHtmlStandalone(ir)
    check exportTo(ir, tbNim) == exportToNimCode(ir)


suite "v0 exporter — SSR/SEO for search engines":
  test "export IR to SEO-optimized static HTML":
    let fixture = """{
      "irVersion": "0.1",
      "meta": { "name": "Meal Planner", "id: "meal-planner" },
      "theme": {
        "palette": { "bg": "#FFF", "surface": "#F7F7F5", "primary": "#2EAADC",
          "accent": "#0F7B6C", "text": "#37352F", "muted": "#787774" },
        "typography": { "titleFont": "sans-serif", "bodyFont": "sans-serif", "scale": 1.0 },
        "shape": { "radius": "6px", "borderWidth": "1px" },
        "motion": { "transition": "150ms ease", "confetti": false },
        "voice": { "default": "Meal Planner" }
      },
      "state": { "count": 0 },
      "derived": {},
      "intents": {},
      "screens": [{
        "id": "main",
        "root": {
          "id": "s1",
          "type": "stack",
          "direction": "vertical",
          "gap": "16px",
          "align": "stretch",
          "children": [
            { "id": "t1", "type": "text", "variant": "title", "value": "Meal Planner" },
            { "id": "b1", "type": "button", "label": "Add Meal", "onTap": [] }
          ]
        }
      }],
      "entry": "main"
    }"""
    let ir = parseIR(parseJson(fixture))
    let html = exportToSsrHtml(ir, description: "Plan your meals", url: "https://mealplanner.app", theme: "light")

    # Meta tags for SEO
    check html.contains("<title>Meal Planner</title>")
    check html.contains("<meta name=\"description\" content=\"Plan your meals\">")
    check html.contains("<meta property=\"og:title\" content=\"Meal Planner\">")
    check html.contains("<meta property=\"og:description\" content=\"Plan your meals\">")
    check html.contains("<meta property=\"og:type\" content=\"website\">")
    check html.contains("<meta name=\"twitter:card\" content=\"summary_large_image\">")

    # Canonical URL
    check html.contains("<link rel=\"canonical\" href=\"https://mealplanner.app\">")
    check html.contains("<meta property=\"og:url\" content=\"https://mealplanner.app\">")

    # JSON-LD structured data
    check html.contains("<script type=\"application/ld+json\">")
    check html.contains("\"@type\": \"WebApplication\"")
    check html.contains("\"name\": \"Meal Planner\"")
    check html.contains("\"url\": \"https://mealplanner.app\"")

    # Semantic HTML
    check html.contains("<h1>Meal Planner</h1>")
    check html.contains("<button type=\"button\">Add Meal</button>")
    check html.contains("<section data-screen=\"main\">")
    check html.contains("<main>")
    check html.contains("<!DOCTYPE html>")

  test "export IR to sitemap.xml":
    let fixture = """{
      "irVersion": "0.1",
      "meta": { "name": "Meal Planner", "id": "meal-planner" },
      "theme": {
        "palette": { "bg": "#FFF", "surface": "#F7F7F5", "primary": "#2EAADC",
          "accent": "#0F7B6C", "text": "#37352F", "muted": "#787774" },
        "typography": { "titleFont": "sans-serif", "bodyFont": "sans-serif", "scale": 1.0 },
        "shape": { "radius": "6px", "borderWidth": "1px" },
        "motion": { "transition": "150ms ease", "confetti": false },
        "voice": { "default": "Meal Planner" }
      },
      "state": {},
      "derived": {},
      "intents": {},
      "screens": [
        { "id": "main", "root": { "id": "s1", "type": "text", "value": "Home" } },
        { "id": "settings", "root": { "id": "s2", "type": "text", "value": "Settings" } }
      ],
      "entry": "main"
    }"""
    let ir = parseIR(parseJson(fixture))
    let sitemap = exportToSitemap(ir, baseUrl: "https://mealplanner.app")

    check sitemap.contains("<?xml version=\"1.0\" encoding=\"UTF-8\"?>")
    check sitemap.contains("<urlset xmlns=\"http://www.sitemaps.org/schemas/sitemap/0.9\">")
    check sitemap.contains("<loc>https://mealplanner.app/main</loc>")
    check sitemap.contains("<loc>https://mealplanner.app/settings</loc>")
    check sitemap.contains("<changefreq>weekly</changefreq>")
    check sitemap.contains("<priority>0.8</priority>")
    check sitemap.contains("</urlset>")

  test "exportTo is byte-identical to the per-target SSR procs (consolidation changed nothing)":
    let fixture = """{
      "irVersion": "0.1",
      "meta": { "name": "Meal Planner", "id": "meal-planner" },
      "theme": {
        "palette": { "bg": "#FFF", "surface": "#F7F7F5", "primary": "#2EAADC",
          "accent": "#0F7B6C", "text": "#37352F", "muted": "#787774" },
        "typography": { "titleFont": "sans-serif", "bodyFont": "sans-serif", "scale": 1.0 },
        "shape": { "radius": "6px", "borderWidth": "1px" },
        "motion": { "transition": "150ms ease", "confetti": false },
        "voice": { "default": "Meal Planner" }
      },
      "state": { "count": 0 },
      "derived": {},
      "intents": {},
      "screens": [{ "id": "main", "root": { "id": "s1", "type": "text", "value": "Home" } }],
      "entry": "main"
    }"""
    let ir = parseIR(parseJson(fixture))
    check exportTo(ir, tbSsrHtml) == exportToSsrHtml(ir)
    check exportTo(ir, tbSitemap) == exportToSitemap(ir)
