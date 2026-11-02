import { PrismaClient } from "@prisma/client";
import { createClient } from "redis";
import dotenv from "dotenv";

dotenv.config();

const prisma = new PrismaClient();

interface SeedCategory {
  name: string;
  slug: string;
}

interface SeedProduct {
  name: string;
  slug: string;
  description: string;
  price: number;
  comparePrice: number | null;
  images: string[];
  stock: number;
  featured: boolean;
  categorySlug: string;
}

const categories: SeedCategory[] = [
  { name: "Electronics", slug: "electronics" },
  { name: "Clothing", slug: "clothing" },
  { name: "Footwear", slug: "footwear" },
  { name: "Accessories", slug: "accessories" },
  { name: "Home & Kitchen", slug: "home-and-kitchen" },
  { name: "Sports", slug: "sports" },
  { name: "Beauty", slug: "beauty" },
  { name: "Books", slug: "books" },
];

const products: SeedProduct[] = [
  // ─── Electronics (10) ─────────────────────────────────────────────
  {
    name: "Studio ANC Wireless Headphones",
    slug: "studio-anc-wireless-headphones",
    description:
      "Over-ear wireless headphones featuring adaptive active noise cancellation, 40mm custom drivers, and up to 35 hours of battery life with USB-C fast charging.",
    price: 229.99,
    comparePrice: 279.99,
    images: [
      "https://images.unsplash.com/photo-1505740420928-5e560c06d30e?auto=format&fit=crop&w=800&q=80",
      "https://images.unsplash.com/photo-1546435770-a3e426bf472b?auto=format&fit=crop&w=800&q=80",
    ],
    stock: 42,
    featured: true,
    categorySlug: "electronics",
  },
  {
    name: "Pulse Pro Wireless Over-Ear Headphones",
    slug: "pulse-pro-wireless-over-ear-headphones",
    description:
      "Lightweight Bluetooth 5.3 headphones engineered for balanced studio clarity, plush memory foam ear cushions, and seamless multipoint device switching.",
    price: 159.0,
    comparePrice: 199.0,
    images: [
      "https://images.unsplash.com/photo-1546435770-a3e426bf472b?auto=format&fit=crop&w=800&q=80",
    ],
    stock: 35,
    featured: false,
    categorySlug: "electronics",
  },
  {
    name: "AeroBuds True Wireless Earbuds",
    slug: "aerobuds-true-wireless-earbuds",
    description:
      "Pocket-sized wireless earbuds with IPX5 sweat resistance, environmental call noise reduction, and a wireless charging case delivering 28 hours of playback.",
    price: 89.99,
    comparePrice: 119.99,
    images: [
      "https://images.unsplash.com/photo-1590658268037-6bf12165a8df?auto=format&fit=crop&w=800&q=80",
    ],
    stock: 68,
    featured: false,
    categorySlug: "electronics",
  },
  {
    name: "ProBook 14 Aluminum Ultrabook",
    slug: "probook-14-aluminum-ultrabook",
    description:
      "Precision-milled aluminum laptop powered by a 10-core processor, 16GB unified memory, 512GB NVMe SSD, and a color-accurate 2.8K IPS anti-glare display.",
    price: 1199.0,
    comparePrice: 1349.0,
    images: [
      "https://images.unsplash.com/photo-1517336714731-489689fd1ca8?auto=format&fit=crop&w=800&q=80",
      "https://images.unsplash.com/photo-1496181133206-80ce9b88a853?auto=format&fit=crop&w=800&q=80",
    ],
    stock: 15,
    featured: true,
    categorySlug: "electronics",
  },
  {
    name: "AirSlim 13 Productivity Laptop",
    slug: "airslim-13-productivity-laptop",
    description:
      "Ultra-thin 2.7 lb portable laptop built for remote work and travel, offering silent fanless operation, backlit keyboard, and 16-hour all-day battery life.",
    price: 899.0,
    comparePrice: 999.0,
    images: [
      "https://images.unsplash.com/photo-1593642632823-8f785ba67e45?auto=format&fit=crop&w=800&q=80",
    ],
    stock: 20,
    featured: false,
    categorySlug: "electronics",
  },
  {
    name: "Vantage Smartwatch Series 5",
    slug: "vantage-smartwatch-series-5",
    description:
      "AMOLED fitness and lifestyle smartwatch with dual-band GPS, continuous heart-rate and sleep tracking, 5ATM water resistance, and 7-day battery endurance.",
    price: 249.0,
    comparePrice: 299.0,
    images: [
      "https://images.unsplash.com/photo-1508685096489-7aacd43bd3b1?auto=format&fit=crop&w=800&q=80",
    ],
    stock: 54,
    featured: true,
    categorySlug: "electronics",
  },
  {
    name: "Lumix Retro Instant & Mirrorless Camera",
    slug: "lumix-retro-mirrorless-camera",
    description:
      "Compact 24MP APS-C mirrorless camera with fast hybrid autofocus, 4K/30p video recording, tactile exposure dials, and a versatile 35mm f/2 prime lens.",
    price: 749.0,
    comparePrice: null,
    images: [
      "https://images.unsplash.com/photo-1526170375885-4d8ecf77b99f?auto=format&fit=crop&w=800&q=80",
      "https://images.unsplash.com/photo-1516035069371-29a1b244cc32?auto=format&fit=crop&w=800&q=80",
    ],
    stock: 18,
    featured: false,
    categorySlug: "electronics",
  },
  {
    name: "Sonosfera 360 Wireless Bluetooth Speaker",
    slug: "sonosfera-360-wireless-bluetooth-speaker",
    description:
      "Room-filling 360-degree portable speaker with dual passive bass radiators, woven acoustic fabric, and 20 hours of continuous wireless playback.",
    price: 129.99,
    comparePrice: 159.99,
    images: [
      "https://images.unsplash.com/photo-1545454675-3531b543be5d?auto=format&fit=crop&w=800&q=80",
      "https://images.unsplash.com/photo-1543512214-318c7553f230?auto=format&fit=crop&w=800&q=80",
    ],
    stock: 47,
    featured: false,
    categorySlug: "electronics",
  },
  {
    name: "KeyCraft 75% Hot-Swappable Mechanical Keyboard",
    slug: "keycraft-75-mechanical-keyboard",
    description:
      "Gasket-mounted 75% mechanical keyboard with pre-lubed tactile switches, PBT double-shot keycaps, customizable RGB backlighting, and tri-mode wireless connectivity.",
    price: 119.0,
    comparePrice: 145.0,
    images: [
      "https://images.unsplash.com/photo-1587829741301-dc798b83add3?auto=format&fit=crop&w=800&q=80",
      "https://images.unsplash.com/photo-1618384887929-16ec33fab9ef?auto=format&fit=crop&w=800&q=80",
    ],
    stock: 60,
    featured: false,
    categorySlug: "electronics",
  },
  {
    name: "UltraView 27 4K USB-C Creator Monitor",
    slug: "ultraview-27-4k-usbc-monitor",
    description:
      "27-inch 4K UHD IPS display covering 99% DCI-P3 color gamut, featuring 65W USB-C single-cable power delivery and a height-adjustable ergonomic stand.",
    price: 399.0,
    comparePrice: null,
    images: [
      "https://images.unsplash.com/photo-1527443224154-c4a3942d3acf?auto=format&fit=crop&w=800&q=80",
      "https://images.unsplash.com/photo-1615663245857-ac93bb7c39e7?auto=format&fit=crop&w=800&q=80",
    ],
    stock: 22,
    featured: false,
    categorySlug: "electronics",
  },

  // ─── Clothing (10) ────────────────────────────────────────────────
  {
    name: "Moto Full-Grain Leather Biker Jacket",
    slug: "moto-full-grain-leather-biker-jacket",
    description:
      "Supple full-grain lambskin leather jacket tailored with asymmetrical YKK metal zippers, quilted shoulder paneling, and a breathable viscose satin lining.",
    price: 289.0,
    comparePrice: 350.0,
    images: [
      "https://images.unsplash.com/photo-1551028719-00167b16eac5?auto=format&fit=crop&w=800&q=80",
    ],
    stock: 19,
    featured: true,
    categorySlug: "clothing",
  },
  {
    name: "Heavyweight Fleece Streetwear Hoodie",
    slug: "heavyweight-fleece-streetwear-hoodie",
    description:
      "420gsm combed organic cotton fleece hoodie featuring a relaxed drop-shoulder silhouette, double-lined hood, and ribbed cuffs built to keep their shape.",
    price: 74.99,
    comparePrice: 95.0,
    images: [
      "https://images.unsplash.com/photo-1556905055-8f358a7a47b2?auto=format&fit=crop&w=800&q=80",
    ],
    stock: 85,
    featured: true,
    categorySlug: "clothing",
  },
  {
    name: "Nordic Insulated Storm Parka",
    slug: "nordic-insulated-storm-parka",
    description:
      "Weather-resistant winter parka crafted with a seam-sealed recycled nylon shell, eco-down thermal fill, and fleece-lined handwarmer pockets.",
    price: 189.0,
    comparePrice: 239.0,
    images: [
      "https://images.unsplash.com/photo-1548883354-7622d03aca27?auto=format&fit=crop&w=800&q=80",
    ],
    stock: 28,
    featured: false,
    categorySlug: "clothing",
  },
  {
    name: "Essential Organic Cotton Crewneck Tee - White",
    slug: "essential-organic-cotton-tee-white",
    description:
      "Everyday staple t-shirt knit from 100% GOTS-certified ring-spun organic cotton with a pre-shrunk finish and reinforced collar ribbing.",
    price: 28.0,
    comparePrice: 35.0,
    images: [
      "https://images.unsplash.com/photo-1521572267360-ee0c2909d518?auto=format&fit=crop&w=800&q=80",
    ],
    stock: 140,
    featured: false,
    categorySlug: "clothing",
  },
  {
    name: "Midnight Relaxed Jersey T-Shirt",
    slug: "midnight-relaxed-jersey-t-shirt",
    description:
      "Soft garment-dyed cotton jersey tee in deep charcoal black with a modern boxy fit, dropped shoulders, and tagless neck comfort.",
    price: 32.0,
    comparePrice: null,
    images: [
      "https://images.unsplash.com/photo-1583743814966-8936f5b7be1a?auto=format&fit=crop&w=800&q=80",
    ],
    stock: 120,
    featured: false,
    categorySlug: "clothing",
  },
  {
    name: "Heritage Selvedge Denim Trucker Jacket",
    slug: "heritage-selvedge-denim-trucker-jacket",
    description:
      "Classic 13.5oz vintage-wash cotton denim jacket featuring antique brass shank buttons, dual flap chest pockets, and adjustable waist tabs.",
    price: 118.0,
    comparePrice: 148.0,
    images: [
      "https://images.unsplash.com/photo-1543076447-215ad9ba6923?auto=format&fit=crop&w=800&q=80",
    ],
    stock: 36,
    featured: false,
    categorySlug: "clothing",
  },
  {
    name: "Slim-Tapered Stretch Selvedge Jeans",
    slug: "slim-tapered-stretch-selvedge-jeans",
    description:
      "Five-pocket everyday denim woven with 98% cotton and 2% elastane for structured comfort, clean fades, and effortless mobility.",
    price: 88.0,
    comparePrice: 110.0,
    images: [
      "https://images.unsplash.com/photo-1541099649105-f69ad21f3246?auto=format&fit=crop&w=800&q=80",
    ],
    stock: 72,
    featured: false,
    categorySlug: "clothing",
  },
  {
    name: "Sienna Pleated Midi Wrap Dress",
    slug: "sienna-pleated-midi-wrap-dress",
    description:
      "Flowing midi wrap dress tailored from breathable Tencel lyocell crepe with subtle waist ties, flutter sleeves, and an effortlessly flattering drape.",
    price: 96.0,
    comparePrice: 125.0,
    images: [
      "https://images.unsplash.com/photo-1595777457583-95e059d581b8?auto=format&fit=crop&w=800&q=80",
    ],
    stock: 44,
    featured: true,
    categorySlug: "clothing",
  },
  {
    name: "Tailored Oxford Button-Down Shirt",
    slug: "tailored-oxford-button-down-shirt",
    description:
      "Crisp brushed-cotton Oxford shirt engineered with mother-of-pearl buttons, single-needle stitching, and a versatile cut suited for office or weekend wear.",
    price: 64.0,
    comparePrice: null,
    images: [
      "https://images.unsplash.com/photo-1602810318383-e386cc2a3ccf?auto=format&fit=crop&w=800&q=80",
    ],
    stock: 64,
    featured: false,
    categorySlug: "clothing",
  },
  {
    name: "Merino Cable-Knit Cozy Cardigan",
    slug: "merino-cable-knit-cozy-cardigan",
    description:
      "Warm, pill-resistant 100% Australian merino wool cardigan finished with horn buttons and deep front patch pockets for effortless layering.",
    price: 112.0,
    comparePrice: 138.0,
    images: [
      "https://images.unsplash.com/photo-1434389677669-e08b4cac3105?auto=format&fit=crop&w=800&q=80",
      "https://images.unsplash.com/photo-1507679799987-c73779587ccf?auto=format&fit=crop&w=800&q=80",
    ],
    stock: 31,
    featured: false,
    categorySlug: "clothing",
  },

  // ─── Footwear (10) ────────────────────────────────────────────────
  {
    name: "Velocity Knit Performance Running Shoes",
    slug: "velocity-knit-performance-running-shoes",
    description:
      "Responsive road-running shoes built with dual-density nitrogen-infused foam midsoles, breathable engineered mesh uppers, and high-traction rubber outsoles.",
    price: 134.99,
    comparePrice: 165.0,
    images: [
      "https://images.unsplash.com/photo-1542291026-7eec264c27ff?auto=format&fit=crop&w=800&q=80",
    ],
    stock: 52,
    featured: true,
    categorySlug: "footwear",
  },
  {
    name: "Court Classic White Leather Sneakers",
    slug: "court-classic-white-leather-sneakers",
    description:
      "Minimalist low-top court sneakers crafted from full-grain Italian calfskin with stitched cupsoles and cushioned OrthoLite insoles.",
    price: 115.0,
    comparePrice: 140.0,
    images: [
      "https://images.unsplash.com/photo-1595950653106-6c9ebd614d3a?auto=format&fit=crop&w=800&q=80",
    ],
    stock: 74,
    featured: true,
    categorySlug: "footwear",
  },
  {
    name: "Highland Waterproof Leather Chelsea Boots",
    slug: "highland-waterproof-leather-chelsea-boots",
    description:
      "Goodyear-welted ankle Chelsea boots featuring weather-sealed waxed leather, elastic side gore panels, and rugged Vibram lugged soles.",
    price: 195.0,
    comparePrice: 240.0,
    images: [
      "https://images.unsplash.com/photo-1608256246200-53e635b5b65f?auto=format&fit=crop&w=800&q=80",
    ],
    stock: 27,
    featured: true,
    categorySlug: "footwear",
  },
  {
    name: "StreetDeck High-Top Canvas Sneakers",
    slug: "streetdeck-high-top-canvas-sneakers",
    description:
      "Heritage vulcanized high-top sneakers with heavy 14oz organic cotton canvas, reinforced suede toe caps, and waffle-grip gum outsoles.",
    price: 78.0,
    comparePrice: 95.0,
    images: [
      "https://images.unsplash.com/photo-1525966222134-fcfa99b8ae77?auto=format&fit=crop&w=800&q=80",
    ],
    stock: 63,
    featured: false,
    categorySlug: "footwear",
  },
  {
    name: "AeroStride Minimalist Studio Trainers",
    slug: "aerostride-minimalist-studio-trainers",
    description:
      "Sleek cross-training sneakers engineered with wide lateral stability outriggers, sock-like knit collars, and zero-break-in comfort.",
    price: 98.0,
    comparePrice: null,
    images: [
      "https://images.unsplash.com/photo-1603808033587-935942847de4?auto=format&fit=crop&w=800&q=80",
    ],
    stock: 49,
    featured: false,
    categorySlug: "footwear",
  },
  {
    name: "Soho Suede Block-Heel Ankle Boots",
    slug: "soho-suede-block-heel-ankle-boots",
    description:
      "Hand-finished suede ankle boots with a walkable 2.5-inch stacked wooden block heel, cushioned arch support, and an easy side zip closure.",
    price: 149.0,
    comparePrice: 185.0,
    images: [
      "https://images.unsplash.com/photo-1543163521-1bf539c55dd2?auto=format&fit=crop&w=800&q=80",
    ],
    stock: 24,
    featured: false,
    categorySlug: "footwear",
  },
  {
    name: "Aurelia Satin Evening Stiletto Heels",
    slug: "aurelia-satin-evening-stiletto-heels",
    description:
      "Refined pointed-toe evening heels wrapped in lustrous satin with memory-foam forefoot padding and delicate adjustable ankle straps.",
    price: 139.0,
    comparePrice: 175.0,
    images: [
      "https://images.unsplash.com/photo-1535043934128-cf0b28d52f95?auto=format&fit=crop&w=800&q=80",
    ],
    stock: 18,
    featured: false,
    categorySlug: "footwear",
  },
  {
    name: "Riviera Braided Leather Flat Sandals",
    slug: "riviera-braided-leather-flat-sandals",
    description:
      "Warm-weather strappy sandals crafted from vegetable-tanned leather with contoured cork-latex footbeds that mold naturally to your stride.",
    price: 68.0,
    comparePrice: 85.0,
    images: [
      "https://images.unsplash.com/photo-1562273138-f46be4ebdf33?auto=format&fit=crop&w=800&q=80",
    ],
    stock: 58,
    featured: false,
    categorySlug: "footwear",
  },
  {
    name: "Vintage Low-Top Canvas Everyday Shoes",
    slug: "vintage-low-top-canvas-everyday-shoes",
    description:
      "Lightweight everyday low-tops featuring washed cotton uppers, brass eyelets, and flexible vulcanized rubber soles for effortless casual styling.",
    price: 62.0,
    comparePrice: null,
    images: [
      "https://images.unsplash.com/photo-1607522370275-f14206abe5d3?auto=format&fit=crop&w=800&q=80",
    ],
    stock: 90,
    featured: false,
    categorySlug: "footwear",
  },
  {
    name: "Apex Urban High-Top Street Trainers",
    slug: "apex-urban-high-top-street-trainers",
    description:
      "Statement high-top streetwear sneakers combining tumbled leather overlays, padded ankle collars, and responsive EVA midsole cushioning.",
    price: 124.0,
    comparePrice: 155.0,
    images: [
      "https://images.unsplash.com/photo-1515955656352-a1fa3ffcd111?auto=format&fit=crop&w=800&q=80",
    ],
    stock: 38,
    featured: false,
    categorySlug: "footwear",
  },

  // ─── Accessories (10) ─────────────────────────────────────────────
  {
    name: "Bauhaus Minimalist Sapphire Wristwatch",
    slug: "bauhaus-minimalist-sapphire-wristwatch",
    description:
      "38mm brushed 316L stainless steel dress watch with scratch-resistant sapphire crystal, Swiss quartz movement, and quick-release Italian leather strap.",
    price: 165.0,
    comparePrice: 210.0,
    images: [
      "https://images.unsplash.com/photo-1523275335684-37898b6baf30?auto=format&fit=crop&w=800&q=80",
    ],
    stock: 33,
    featured: true,
    categorySlug: "accessories",
  },
  {
    name: "Heritage Tan Leather Analog Watch",
    slug: "heritage-tan-leather-analog-watch",
    description:
      "Classic field-inspired timepiece featuring luminous hands, 50m water resistance, and a vegetable-tanned saddle leather strap that develops rich patina.",
    price: 142.0,
    comparePrice: 179.0,
    images: [
      "https://images.unsplash.com/photo-1524592094714-0f0654e20314?auto=format&fit=crop&w=800&q=80",
    ],
    stock: 29,
    featured: false,
    categorySlug: "accessories",
  },
  {
    name: "Chronos Steel Mesh Chronograph Watch",
    slug: "chronos-steel-mesh-chronograph-watch",
    description:
      "Precision chronograph watch equipped with three sub-dials, date complication, Milanese stainless mesh bracelet, and hardened mineral glass.",
    price: 199.0,
    comparePrice: null,
    images: [
      "https://images.unsplash.com/photo-1533139502658-0198f920d8e8?auto=format&fit=crop&w=800&q=80",
    ],
    stock: 21,
    featured: false,
    categorySlug: "accessories",
  },
  {
    name: "Solstice Polarized Acetate Sunglasses",
    slug: "solstice-polarized-acetate-sunglasses",
    description:
      "Hand-polished Mazzucchelli cellulose acetate frames fitted with 100% UV400 polarized CR-39 lenses and five-barrel stainless hinges.",
    price: 89.0,
    comparePrice: 115.0,
    images: [
      "https://images.unsplash.com/photo-1511499767150-a48a237f0083?auto=format&fit=crop&w=800&q=80",
    ],
    stock: 64,
    featured: true,
    categorySlug: "accessories",
  },
  {
    name: "Nomad 24L Weatherproof Commuter Backpack",
    slug: "nomad-24l-weatherproof-commuter-backpack",
    description:
      "Water-repellent ballistic nylon backpack with a suspended 16-inch laptop compartment, luggage pass-through strap, and hidden passport pocket.",
    price: 129.0,
    comparePrice: 159.0,
    images: [
      "https://images.unsplash.com/photo-1553062407-98eeb64c6a62?auto=format&fit=crop&w=800&q=80",
    ],
    stock: 46,
    featured: true,
    categorySlug: "accessories",
  },
  {
    name: "Trailblazer Waxed Canvas Daypack",
    slug: "trailblazer-waxed-canvas-daypack",
    description:
      "Rugged 18L everyday rucksack crafted from weather-treated waxed cotton canvas with full-grain leather lash tabs and brass buckle closures.",
    price: 94.0,
    comparePrice: 118.0,
    images: [
      "https://images.unsplash.com/photo-1523469202498-5aca1ea1184b?auto=format&fit=crop&w=800&q=80",
    ],
    stock: 39,
    featured: false,
    categorySlug: "accessories",
  },
  {
    name: "Artisan Full-Grain Leather Bifold Wallet",
    slug: "artisan-full-grain-leather-bifold-wallet",
    description:
      "Slim RFID-blocking bifold wallet hand-stitched from full-grain vegetable-tanned cowhide with six card slots and a full-length bill divider.",
    price: 49.99,
    comparePrice: 65.0,
    images: [
      "https://images.unsplash.com/photo-1627123424574-724758594e93?auto=format&fit=crop&w=800&q=80",
    ],
    stock: 95,
    featured: false,
    categorySlug: "accessories",
  },
  {
    name: "Classic Bridle Leather Dress Belt",
    slug: "classic-bridle-leather-dress-belt",
    description:
      "1.25-inch English bridle leather belt finished with burnished edges, solid brushed-nickel buckle, and reinforced keepers for lasting durability.",
    price: 44.0,
    comparePrice: null,
    images: [
      "https://images.unsplash.com/photo-1624378439575-d8705ad7ae80?auto=format&fit=crop&w=800&q=80",
    ],
    stock: 80,
    featured: false,
    categorySlug: "accessories",
  },
  {
    name: "Organic Heavy Canvas Market Tote Bag",
    slug: "organic-heavy-canvas-market-tote-bag",
    description:
      "Spacious 16oz organic cotton canvas tote engineered with reinforced webbed handles, an interior zip pouch, and a flat gusseted base.",
    price: 34.0,
    comparePrice: 42.0,
    images: [
      "https://images.unsplash.com/photo-1544816155-12df9643f363?auto=format&fit=crop&w=800&q=80",
    ],
    stock: 110,
    featured: false,
    categorySlug: "accessories",
  },
  {
    name: "Everyday Carry Tech & Travel Organizer",
    slug: "everyday-carry-tech-travel-organizer",
    description:
      "Compact structured pouch featuring elastic cable loops, microfiber-lined sunglasses pocket, and clamshell zip opening for clutter-free travel.",
    price: 39.0,
    comparePrice: 49.0,
    images: [
      "https://images.unsplash.com/photo-1491933382434-500287f9b54b?auto=format&fit=crop&w=800&q=80",
      "https://images.unsplash.com/photo-1509319117193-57bab727e09d?auto=format&fit=crop&w=800&q=80",
    ],
    stock: 76,
    featured: false,
    categorySlug: "accessories",
  },

  // ─── Home & Kitchen (10) ──────────────────────────────────────────
  {
    name: "Precision Variable-Temp Gooseneck Kettle",
    slug: "precision-variable-temp-gooseneck-kettle",
    description:
      "1.0L matte stainless steel electric pour-over kettle with degree-by-degree PID temperature control, built-in brew stopwatch, and 60-minute hold mode.",
    price: 89.99,
    comparePrice: 115.0,
    images: [
      "https://images.unsplash.com/photo-1594213114663-d94db9b17125?auto=format&fit=crop&w=800&q=80",
    ],
    stock: 41,
    featured: true,
    categorySlug: "home-and-kitchen",
  },
  {
    name: "Architect Brass & Matte Desk Lamp",
    slug: "architect-brass-matte-desk-lamp",
    description:
      "Adjustable task lamp pairing a weighted cast-iron base, warm 3000K flicker-free LED bulb, and precision brass swivel joints for focused reading.",
    price: 78.0,
    comparePrice: 98.0,
    images: [
      "https://images.unsplash.com/photo-1507473885765-e6ed057f782c?auto=format&fit=crop&w=800&q=80",
    ],
    stock: 34,
    featured: false,
    categorySlug: "home-and-kitchen",
  },
  {
    name: "Handcrafted Matte Stoneware Coffee Mug",
    slug: "handcrafted-matte-stoneware-coffee-mug",
    description:
      "12oz wheel-thrown ceramic stoneware mug glazed in satin alabaster finish, retaining heat comfortably and safe for both dishwasher and microwave.",
    price: 22.0,
    comparePrice: 28.0,
    images: [
      "https://images.unsplash.com/photo-1514432324607-a09d9b4aefdd?auto=format&fit=crop&w=800&q=80",
    ],
    stock: 135,
    featured: false,
    categorySlug: "home-and-kitchen",
  },
  {
    name: "Barista Pro 15-Bar Espresso Machine",
    slug: "barista-pro-15-bar-espresso-machine",
    description:
      "Compact stainless steel espresso maker featuring a commercial 58mm portafilter, rapid thermoblock heating, and an articulated microfoam steam wand.",
    price: 349.0,
    comparePrice: 429.0,
    images: [
      "https://images.unsplash.com/photo-1517256064527-09c73fc73e38?auto=format&fit=crop&w=800&q=80",
    ],
    stock: 16,
    featured: true,
    categorySlug: "home-and-kitchen",
  },
  {
    name: "Borosilicate Pour-Over Coffee Carafe Set",
    slug: "borosilicate-pour-over-coffee-carafe-set",
    description:
      "600ml hand-blown borosilicate glass dripper and server with a removable walnut collar and permanent laser-etched stainless filter.",
    price: 44.0,
    comparePrice: null,
    images: [
      "https://images.unsplash.com/photo-1495474472287-4d71bcdd2085?auto=format&fit=crop&w=800&q=80",
    ],
    stock: 67,
    featured: false,
    categorySlug: "home-and-kitchen",
  },
  {
    name: "Seki 8-Inch Damascus Chef Knife",
    slug: "seki-8-inch-damascus-chef-knife",
    description:
      "67-layer VG-10 Damascus steel chef knife honed to a 15-degree double bevel edge and balanced with an ergonomic stabilized pakkawood handle.",
    price: 118.0,
    comparePrice: 149.0,
    images: [
      "https://images.unsplash.com/photo-1593618998160-e34014e67546?auto=format&fit=crop&w=800&q=80",
    ],
    stock: 30,
    featured: true,
    categorySlug: "home-and-kitchen",
  },
  {
    name: "Tri-Ply Stainless Steel 8-Piece Cookware Set",
    slug: "tri-ply-stainless-steel-cookware-set",
    description:
      "Clad aluminum-core stainless cookware engineered for fast, even heat distribution across induction, gas, and electric ranges up to 500°F.",
    price: 249.0,
    comparePrice: 319.0,
    images: [
      "https://images.unsplash.com/photo-1556911220-e15b29be8c8f?auto=format&fit=crop&w=800&q=80",
      "https://images.unsplash.com/photo-1556910103-1c02745aae4d?auto=format&fit=crop&w=800&q=80",
    ],
    stock: 23,
    featured: false,
    categorySlug: "home-and-kitchen",
  },
  {
    name: "Acacia & Ceramic Pantry Storage Set",
    slug: "acacia-ceramic-pantry-storage-set",
    description:
      "Set of four airtight glazed stoneware canisters topped with silicone-sealed acacia wood lids to keep coffee beans, grains, and spices fresh.",
    price: 54.0,
    comparePrice: 68.0,
    images: [
      "https://images.unsplash.com/photo-1588854337236-6889d631faa8?auto=format&fit=crop&w=800&q=80",
    ],
    stock: 56,
    featured: false,
    categorySlug: "home-and-kitchen",
  },
  {
    name: "Emerald Velvet Two-Seater Studio Sofa",
    slug: "emerald-velvet-two-seater-studio-sofa",
    description:
      "Mid-century compact loveseat upholstered in stain-resistant performance velvet over a kiln-dried solid hardwood frame and tapered brass legs.",
    price: 599.0,
    comparePrice: 720.0,
    images: [
      "https://images.unsplash.com/photo-1555041469-a586c61ea9bc?auto=format&fit=crop&w=800&q=80",
    ],
    stock: 9,
    featured: false,
    categorySlug: "home-and-kitchen",
  },
  {
    name: "Scandi Molded Accent Lounge Chair",
    slug: "scandi-molded-accent-lounge-chair",
    description:
      "Ergonomic accent chair combining a contoured bouclé-upholstered seat shell with solid ash wood legs, ideal for reading nooks and living rooms.",
    price: 279.0,
    comparePrice: null,
    images: [
      "https://images.unsplash.com/photo-1586023492125-27b2c045efd7?auto=format&fit=crop&w=800&q=80",
      "https://images.unsplash.com/photo-1538688525198-9b88f6f53126?auto=format&fit=crop&w=800&q=80",
    ],
    stock: 14,
    featured: false,
    categorySlug: "home-and-kitchen",
  },

  // ─── Sports (10) ──────────────────────────────────────────────────
  {
    name: "ZenGrip Natural Cork & Rubber Yoga Mat",
    slug: "zengrip-natural-cork-rubber-yoga-mat",
    description:
      "Extra-wide 5mm sustainably harvested cork yoga mat backed with natural tree rubber for superior wet-grip traction during hot yoga and vinyasa.",
    price: 68.0,
    comparePrice: 85.0,
    images: [
      "https://images.unsplash.com/photo-1544367567-0f2fcb009e0b?auto=format&fit=crop&w=800&q=80",
    ],
    stock: 62,
    featured: true,
    categorySlug: "sports",
  },
  {
    name: "ProAlign Eco TPE Exercise Mat",
    slug: "proalign-eco-tpe-exercise-mat",
    description:
      "6mm high-density closed-cell cushioning mat featuring laser-etched posture alignment lines and an included breathable cotton carry strap.",
    price: 42.0,
    comparePrice: 55.0,
    images: [
      "https://images.unsplash.com/photo-1545205597-3d9d02c29597?auto=format&fit=crop&w=800&q=80",
    ],
    stock: 79,
    featured: false,
    categorySlug: "sports",
  },
  {
    name: "IronCore Rubber Hex Dumbbell Pair (2x25 lb)",
    slug: "ironcore-rubber-hex-dumbbell-pair",
    description:
      "Solid cast-iron dumbbells encased in odor-free virgin rubber with anti-roll hexagonal heads and medium-knurled chrome steel handles.",
    price: 94.0,
    comparePrice: 115.0,
    images: [
      "https://images.unsplash.com/photo-1517838277536-f5f99be501cd?auto=format&fit=crop&w=800&q=80",
    ],
    stock: 34,
    featured: true,
    categorySlug: "sports",
  },
  {
    name: "Titan Olympic Barbell & Bumper Plate Kit",
    slug: "titan-olympic-barbell-bumper-plate-kit",
    description:
      "45 lb chrome Olympic barbell paired with precision-calibrated rubber bumper plates designed for deadlifts, squats, and home strength garages.",
    price: 299.0,
    comparePrice: 360.0,
    images: [
      "https://images.unsplash.com/photo-1584735935682-2f2b69dff9d2?auto=format&fit=crop&w=800&q=80",
    ],
    stock: 15,
    featured: false,
    categorySlug: "sports",
  },
  {
    name: "Kinetics Cast-Iron Kettlebell Conditioning Set",
    slug: "kinetics-cast-iron-kettlebell-set",
    description:
      "Powder-coated single-cast kettlebells with flat machined bases and wide smooth handles for swings, Turkish get-ups, and metabolic circuits.",
    price: 119.0,
    comparePrice: null,
    images: [
      "https://images.unsplash.com/photo-1540497077202-7c8a3999166f?auto=format&fit=crop&w=800&q=80",
    ],
    stock: 26,
    featured: false,
    categorySlug: "sports",
  },
  {
    name: "FlexPro 5-Level Fabric Resistance Band Kit",
    slug: "flexpro-5-level-fabric-resistance-band-kit",
    description:
      "Non-slip woven cotton-latex resistance bands ranging from 10 to 50 lbs, complete with ankle cuffs, door anchor, and mesh travel pouch.",
    price: 29.99,
    comparePrice: 39.99,
    images: [
      "https://images.unsplash.com/photo-1571019613454-1cb2f99b2d8b?auto=format&fit=crop&w=800&q=80",
      "https://images.unsplash.com/photo-1518611012118-696072aa579a?auto=format&fit=crop&w=800&q=80",
    ],
    stock: 105,
    featured: false,
    categorySlug: "sports",
  },
  {
    name: "CourtMaster Official Indoor/Outdoor Basketball",
    slug: "courtmaster-official-composite-basketball",
    description:
      "Regulation size-7 basketball wrapped in hygroscopic microfiber composite leather with deep pebbled channels for confident ball handling.",
    price: 38.0,
    comparePrice: 48.0,
    images: [
      "https://images.unsplash.com/photo-1546519638-68e109498ffc?auto=format&fit=crop&w=800&q=80",
    ],
    stock: 70,
    featured: false,
    categorySlug: "sports",
  },
  {
    name: "AeroCarbon Pro Graphite Tennis Racket",
    slug: "aerocarbon-pro-graphite-tennis-racket",
    description:
      "Pre-strung 100 sq. in. tournament tennis racket forged from high-modulus carbon graphite for crisp spin generation and arm-friendly vibration dampening.",
    price: 149.0,
    comparePrice: 185.0,
    images: [
      "https://images.unsplash.com/photo-1622279457486-62dcc4a431d6?auto=format&fit=crop&w=800&q=80",
    ],
    stock: 24,
    featured: false,
    categorySlug: "sports",
  },
  {
    name: "StrikePro Thermo-Bonded Match Soccer Ball",
    slug: "strikepro-thermo-bonded-match-soccer-ball",
    description:
      "FIFA-spec size-5 match soccer ball featuring seamless thermally bonded polyurethane panels for predictable flight and minimal water absorption.",
    price: 45.0,
    comparePrice: null,
    images: [
      "https://images.unsplash.com/photo-1574629810360-7efbbe195018?auto=format&fit=crop&w=800&q=80",
    ],
    stock: 64,
    featured: false,
    categorySlug: "sports",
  },
  {
    name: "VeloCity 16-Speed Urban Commuter Bike",
    slug: "velocity-16-speed-urban-commuter-bike",
    description:
      "Butted chromoly steel city bicycle fitted with 700x32c puncture-resistant tires, mechanical disc brakes, and smooth 16-speed road gearing.",
    price: 549.0,
    comparePrice: 649.0,
    images: [
      "https://images.unsplash.com/photo-1485965120184-e220f721d03e?auto=format&fit=crop&w=800&q=80",
      "https://images.unsplash.com/photo-1602143407151-7111542de6e8?auto=format&fit=crop&w=800&q=80",
    ],
    stock: 11,
    featured: true,
    categorySlug: "sports",
  },

  // ─── Beauty (10) ──────────────────────────────────────────────────
  {
    name: "HydraPure Hyaluronic Barrier Moisturizer",
    slug: "hydrapure-hyaluronic-barrier-moisturizer",
    description:
      "Fragrance-free daily gel-cream formulated with multi-molecular hyaluronic acid, ceramides, and squalane to lock in 48-hour skin hydration.",
    price: 36.0,
    comparePrice: 45.0,
    images: [
      "https://images.unsplash.com/photo-1556228720-195a672e8a03?auto=format&fit=crop&w=800&q=80",
    ],
    stock: 82,
    featured: true,
    categorySlug: "beauty",
  },
  {
    name: "Lumina 15% Vitamin C Brightening Serum",
    slug: "lumina-vitamin-c-brightening-serum",
    description:
      "Stabilized L-ascorbic acid facial serum blended with ferulic acid and vitamin E to visibly brighten dark spots and boost collagen radiance.",
    price: 44.0,
    comparePrice: 54.0,
    images: [
      "https://images.unsplash.com/photo-1620916566398-39f1143ab7be?auto=format&fit=crop&w=800&q=80",
    ],
    stock: 65,
    featured: true,
    categorySlug: "beauty",
  },
  {
    name: "SolGuard Mineral SPF 50 Daily Sunscreen",
    slug: "solguard-mineral-spf-50-sunscreen",
    description:
      "Sheer non-nano zinc oxide broad-spectrum SPF 50 fluid enriched with niacinamide and green tea extract, leaving zero white cast under makeup.",
    price: 29.0,
    comparePrice: null,
    images: [
      "https://images.unsplash.com/photo-1598440947619-2c35fc9aa908?auto=format&fit=crop&w=800&q=80",
    ],
    stock: 94,
    featured: false,
    categorySlug: "beauty",
  },
  {
    name: "Botanica Shea & Chamomile Body Lotion",
    slug: "botanica-shea-chamomile-body-lotion",
    description:
      "Fast-absorbing organic body emulsion infused with cold-pressed shea butter, Roman chamomile, and jojoba oil to soothe dry sensitive skin.",
    price: 24.0,
    comparePrice: 30.0,
    images: [
      "https://images.unsplash.com/photo-1535585209827-a15fcdbc4c2d?auto=format&fit=crop&w=800&q=80",
    ],
    stock: 88,
    featured: false,
    categorySlug: "beauty",
  },
  {
    name: "Atelier 10-Piece Vegan Makeup Brush Set",
    slug: "atelier-10-piece-vegan-makeup-brush-set",
    description:
      "Cruelty-free pro brush collection crafted with ultra-plush synthetic taklon bristles, weighted aluminum ferrules, and a linen roll case.",
    price: 48.0,
    comparePrice: 62.0,
    images: [
      "https://images.unsplash.com/photo-1522337360788-8b13dee7a37e?auto=format&fit=crop&w=800&q=80",
    ],
    stock: 51,
    featured: false,
    categorySlug: "beauty",
  },
  {
    name: "SilkSkin Luminous Serum Liquid Foundation",
    slug: "silkskin-luminous-serum-liquid-foundation",
    description:
      "Buildable medium-coverage foundation infused with botanical peptides for a breathable second-skin satin finish that lasts up to 12 hours.",
    price: 42.0,
    comparePrice: 50.0,
    images: [
      "https://images.unsplash.com/photo-1522335789203-aabd1fc54bc9?auto=format&fit=crop&w=800&q=80",
    ],
    stock: 57,
    featured: false,
    categorySlug: "beauty",
  },
  {
    name: "Velvet Kiss Matte Crimson Lipstick",
    slug: "velvet-kiss-matte-crimson-lipstick",
    description:
      "Highly pigmented soft-matte lipstick enriched with mango seed butter and rosehip oil for weightless one-swipe color without feathering.",
    price: 22.0,
    comparePrice: 28.0,
    images: [
      "https://images.unsplash.com/photo-1586495777744-4413f21062fa?auto=format&fit=crop&w=800&q=80",
    ],
    stock: 112,
    featured: false,
    categorySlug: "beauty",
  },
  {
    name: "Solaris Citrus Neroli Eau de Parfum",
    slug: "solaris-citrus-neroli-eau-de-parfum",
    description:
      "Bright Mediterranean fragrance opening with Calabrian bergamot and neroli blossom over a warm base of white cedar and clean musk (50ml).",
    price: 92.0,
    comparePrice: 115.0,
    images: [
      "https://images.unsplash.com/photo-1594035910387-fea47794261f?auto=format&fit=crop&w=800&q=80",
    ],
    stock: 36,
    featured: true,
    categorySlug: "beauty",
  },
  {
    name: "Orientale Midnight Oud Eau de Toilette",
    slug: "orientale-midnight-oud-eau-de-toilette",
    description:
      "Smoky evening scent layering spiced cardamom, saffron, and aged agarwood with velvety ambergris for remarkable longevity (100ml).",
    price: 128.0,
    comparePrice: 155.0,
    images: [
      "https://images.unsplash.com/photo-1547887537-6158d64c35b3?auto=format&fit=crop&w=800&q=80",
      "https://images.unsplash.com/photo-1523293182086-7651a899d37f?auto=format&fit=crop&w=800&q=80",
    ],
    stock: 25,
    featured: false,
    categorySlug: "beauty",
  },
  {
    name: "Calm Meadow Lavender Soy Aromatherapy Candle",
    slug: "calm-meadow-lavender-soy-candle",
    description:
      "Hand-poured 9oz natural soy and coconut wax candle scented with French lavender, clary sage, and eucalyptus essential oils for a 50-hour clean burn.",
    price: 26.0,
    comparePrice: null,
    images: [
      "https://images.unsplash.com/photo-1603006905003-be475563bc59?auto=format&fit=crop&w=800&q=80",
    ],
    stock: 90,
    featured: false,
    categorySlug: "beauty",
  },

  // ─── Books (10) ───────────────────────────────────────────────────
  {
    name: "The Midnight Library Collector's Hardcover",
    slug: "midnight-library-collectors-hardcover",
    description:
      "Foil-stamped clothbound collector's edition of the international bestselling contemporary novel exploring choices, regret, and second chances.",
    price: 24.99,
    comparePrice: 32.0,
    images: [
      "https://images.unsplash.com/photo-1512820790803-83ca734da794?auto=format&fit=crop&w=800&q=80",
    ],
    stock: 58,
    featured: true,
    categorySlug: "books",
  },
  {
    name: "Stoic Meditations: Annotated Hardcover",
    slug: "stoic-meditations-annotated-hardcover",
    description:
      "Modern translation with historical commentary on classical Stoic philosophy, printed on archival cream paper with sewn Smyth binding.",
    price: 21.5,
    comparePrice: 28.0,
    images: [
      "https://images.unsplash.com/photo-1497633762265-9d179a990aa6?auto=format&fit=crop&w=800&q=80",
    ],
    stock: 64,
    featured: false,
    categorySlug: "books",
  },
  {
    name: "Grid & Form: Modern Typography Systems",
    slug: "grid-and-form-modern-typography-systems",
    description:
      "Comprehensive 320-page visual reference covering Swiss grid layouts, editorial hierarchy, and digital type pairing for designers and engineers.",
    price: 46.0,
    comparePrice: 58.0,
    images: [
      "https://images.unsplash.com/photo-1524578271613-d550eacf6090?auto=format&fit=crop&w=800&q=80",
    ],
    stock: 31,
    featured: true,
    categorySlug: "books",
  },
  {
    name: "Nordic Living: Architecture & Interior Monograph",
    slug: "nordic-living-architecture-monograph",
    description:
      "Oversized hardcover coffee-table book showcasing 40 timber and concrete residences across Scandinavia with architectural floor plans and essays.",
    price: 54.0,
    comparePrice: 68.0,
    images: [
      "https://images.unsplash.com/photo-1525097487452-6278ff080c31?auto=format&fit=crop&w=800&q=80",
    ],
    stock: 22,
    featured: false,
    categorySlug: "books",
  },
  {
    name: "Classic American Novels Slipcase Edition",
    slug: "classic-american-novels-slipcase-edition",
    description:
      "Linen-bound commemorative edition featuring deckle-edge pages, ribbon bookmark, and an introductory essay on 20th-century literary modernism.",
    price: 29.99,
    comparePrice: null,
    images: [
      "https://images.unsplash.com/photo-1543002588-bfa74002ed7e?auto=format&fit=crop&w=800&q=80",
    ],
    stock: 44,
    featured: false,
    categorySlug: "books",
  },
  {
    name: "Echoes of Tomorrow: Sci-Fi Anthology",
    slug: "echoes-of-tomorrow-scifi-anthology",
    description:
      "Award-winning speculative fiction collection bringing together twelve visionary short stories on artificial intelligence, orbital colonies, and deep time.",
    price: 18.99,
    comparePrice: 24.0,
    images: [
      "https://images.unsplash.com/photo-1495640388908-05fa85288e61?auto=format&fit=crop&w=800&q=80",
    ],
    stock: 73,
    featured: false,
    categorySlug: "books",
  },
  {
    name: "Seasonal Table: 100 Plant-Forward Recipes",
    slug: "seasonal-table-plant-forward-recipes",
    description:
      "Full-color hardcover cookbook celebrating vibrant seasonal produce, homemade pantry ferments, and weeknight grain bowls with step-by-step photography.",
    price: 34.0,
    comparePrice: 42.0,
    images: [
      "https://images.unsplash.com/photo-1544947950-fa07a98d237f?auto=format&fit=crop&w=800&q=80",
    ],
    stock: 48,
    featured: true,
    categorySlug: "books",
  },
  {
    name: "A5 Leatherbound Dotted Bullet Journal",
    slug: "a5-leatherbound-dotted-bullet-journal",
    description:
      "192-page lay-flat notebook crafted with bleed-resistant 120gsm ivory dot-grid paper, dual satin bookmarks, and a supple vegan leather cover.",
    price: 19.99,
    comparePrice: 25.0,
    images: [
      "https://images.unsplash.com/photo-1517842645767-c639042777db?auto=format&fit=crop&w=800&q=80",
    ],
    stock: 115,
    featured: false,
    categorySlug: "books",
  },
  {
    name: "Deep Focus: 90-Day Productivity & Reflection Planner",
    slug: "deep-focus-90-day-productivity-planner",
    description:
      "Structured undated daily planner designed around time-blocking, weekly habit reviews, and evening gratitude prompts to support intentional work.",
    price: 22.0,
    comparePrice: null,
    images: [
      "https://images.unsplash.com/photo-1506784983877-45594efa4cbe?auto=format&fit=crop&w=800&q=80",
    ],
    stock: 86,
    featured: false,
    categorySlug: "books",
  },
  {
    name: "Atlas of the Cosmos: Illustrated Astronomy Guide",
    slug: "atlas-of-the-cosmos-astronomy-guide",
    description:
      "Richly illustrated journey through nebulae, exoplanets, and deep-space observatories combining high-resolution telescope imagery with accessible astrophysics.",
    price: 39.0,
    comparePrice: 49.0,
    images: [
      "https://images.unsplash.com/photo-1532012197267-da84d127e765?auto=format&fit=crop&w=800&q=80",
      "https://images.unsplash.com/photo-1461360370896-922624d12aa1?auto=format&fit=crop&w=800&q=80",
    ],
    stock: 37,
    featured: false,
    categorySlug: "books",
  },
];

async function invalidateRedisCaches(): Promise<void> {
  const redisUrl = process.env.REDIS_URL || "redis://localhost:6379";
  const client = createClient({ url: redisUrl });

  client.on("error", (err) => {
    console.warn("Redis warning during cache invalidation:", err.message);
  });

  try {
    await client.connect();
    const patterns = ["products:*", "product:*", "categories*"];
    let deletedCount = 0;

    for (const pattern of patterns) {
      const keys = await client.keys(pattern);
      if (keys.length > 0) {
        await client.del(keys);
        deletedCount += keys.length;
      }
    }

    console.log(`Invalidated ${deletedCount} Redis cache key(s).`);
  } catch (err) {
    console.warn(
      "Could not invalidate Redis cache (ensure Redis is reachable via REDIS_URL):",
      err instanceof Error ? err.message : err
    );
  } finally {
    if (client.isOpen) {
      await client.quit();
    }
  }
}

async function seed(): Promise<void> {
  console.log("Starting idempotent product-service database seed...");

  const categoryMap = new Map<string, string>();

  for (const category of categories) {
    const existing = await prisma.category.findFirst({
      where: {
        OR: [{ slug: category.slug }, { name: category.name }],
      },
    });

    const savedCategory = existing
      ? await prisma.category.update({
          where: { id: existing.id },
          data: { name: category.name, slug: category.slug },
        })
      : await prisma.category.create({
          data: { name: category.name, slug: category.slug },
        });

    categoryMap.set(category.slug, savedCategory.id);
  }

  console.log(`Upserted ${categoryMap.size} categories.`);

  let seededProductsCount = 0;
  for (const product of products) {
    const categoryId = categoryMap.get(product.categorySlug);
    if (!categoryId) {
      throw new Error(`Missing category for slug: ${product.categorySlug}`);
    }

    await prisma.product.upsert({
      where: { slug: product.slug },
      update: {
        name: product.name,
        description: product.description,
        price: product.price,
        comparePrice: product.comparePrice,
        images: product.images,
        // Preserve live inventory on subsequent seed runs and invalidate stale versions.
        version: { increment: 1 },
        featured: product.featured,
        categoryId,
      },
      create: {
        name: product.name,
        slug: product.slug,
        description: product.description,
        price: product.price,
        comparePrice: product.comparePrice,
        images: product.images,
        stock: product.stock,
        featured: product.featured,
        categoryId,
      },
    });

    seededProductsCount += 1;
  }

  console.log(`Upserted ${seededProductsCount} products across ${categories.length} categories.`);

  await invalidateRedisCaches();

  const [totalCategories, totalProducts] = await Promise.all([
    prisma.category.count(),
    prisma.product.count(),
  ]);

  console.log(`Database totals -> Categories: ${totalCategories}, Products: ${totalProducts}`);
}

seed()
  .catch((error) => {
    console.error("Seed failed:", error);
    process.exitCode = 1;
  })
  .finally(async () => {
    await prisma.$disconnect();
  });
