# AI supply chain map

Money flows down this list (end users pay apps, apps pay clouds, clouds buy hardware). Physical supply flows up. Trace news in both directions.

| Layer | Depends on | Sells to | Signals to watch | Typical risks |
|---|---|---|---|---|
| Software / apps | Models, cloud | Enterprises, consumers | AI revenue, seat growth, retention | Model providers absorbing the product |
| Models / labs | Compute, capital | Apps, enterprises | Releases, revenue run-rate, funding, token prices | Cash burn, commoditization |
| Hyperscalers | Chips, power, land | Labs, enterprises | Capex guidance, cloud growth, backlog, free cash flow | Capex outrunning revenue |
| Neoclouds | Nvidia allocation, debt | Labs, hyperscalers | Utilization, GPU rental prices, credit spreads | Leverage, customer concentration, GPU depreciation |
| Data center REITs | Power, land | Clouds, enterprises | Leasing, vacancy, delays | Rates, local opposition |
| Energy | Fuel, permits | Data centers, grid | PPAs, interconnection queues, power prices | Regulation, long build times |
| Power & cooling gear | Copper, steel, transformers | Data centers | Backlog, book-to-bill, lead times | Order cancellations |
| Servers / ODM | Chips, memory | Clouds, enterprises | AI server backlog, gross margin | Thin margins, inventory |
| Networking / optics | Silicon, lasers, fiber | Clouds | 800G/1.6T demand, co-packaged optics | Technology transitions |
| Memory / storage | Equipment, wafers | Chipmakers, servers | HBM share, DRAM/NAND contract prices | Classic boom-bust cycle |
| Compute chips | Foundry, HBM, packaging, EDA | Clouds, labs, servers | Data center revenue, custom ASIC wins | In-house silicon, export controls |
| Packaging & test | Equipment, substrates | Chipmakers, foundries | CoWoS capacity | Capacity overshoot |
| Foundry | Equipment, materials, power | Chip designers | Monthly revenue (TSMC ~10th), node utilization | Taiwan geopolitics |
| Equipment | Precision parts, optics | Foundries, memory | Orders, WFE forecasts, China share | Fab capex cuts, export controls |
| Design tools (EDA) | Talent, IP | Chip designers | Bookings | China restrictions |
| Materials | Mines, chemistry | Fabs, equipment, grid | Wafer prices, rare earths, copper | Export bans, concentration |

## Leading indicators, earliest to latest

1. Lab revenue and funding: can the end demand pay for the buildout?
2. Hyperscaler capex guidance: sets demand for nearly every hardware layer
3. TSMC monthly revenue, Taiwan/Korea export data
4. Memory contract prices, GPU rental prices
5. Equipment orders and power-gear backlog
6. Credit: spreads on Oracle, neoclouds, data center debt

## Common second-order chains

- Hyperscaler cuts capex -> chips -> memory, networking, servers -> power gear -> equipment
- Cheaper or more efficient model -> fear for compute demand, but possible gain for apps and inference
- Export controls -> China revenue at chips, equipment, EDA; possible gain for domestic Chinese suppliers
- HBM shortage -> caps accelerator shipments; commodity DRAM tightens too and squeezes PC/phone margins
- Taiwan disruption -> nearly all advanced compute
- Financing stress at a major lab -> its cloud providers, neoclouds, then their chip orders
