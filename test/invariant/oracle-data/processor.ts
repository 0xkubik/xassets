const { Client } = require("pg")
const fs = require("fs")
const path = require("path")
require("dotenv/config")

interface PriceData {
  timestamp: number
  price: number
}

interface ProcessedData {
  [asset: string]: PriceData[]
}

// Map database asset names to symbols used in contracts
const assetSymbolMap: { [key: string]: string } = {
  "XAU/USD": "xau",
  "ETH/USD": "weth",
  "BTC/USD": "wbtc",
  "MSFT/USD": "msft",
  "AAPL/USD": "aapl",
  "NFLX/USD": "nflx",
  "NVDA/USD": "nvda",
  "AMZN/USD": "amzn",
}

async function processData() {
  const client = new Client({
    user: "postgres",
    host: "localhost",
    database: "postgres",
    password: "postgres",
    port: 5432,
  })

  try {
    await client.connect()
    console.log("Connected to the database.")

    const res = await client.query(
      'SELECT asset, timestamp, price FROM "dia_oracle_update" ORDER BY timestamp ASC'
    )

    const processedData: ProcessedData = {}

    for (const row of res.rows) {
      const assetSymbol = assetSymbolMap[row.asset]
      if (!assetSymbol) {
        // Skip assets not in our map
        continue
      }

      if (!processedData[assetSymbol]) {
        processedData[assetSymbol] = []
      }

      // Price is numeric in DB, convert to string for Solidity (uint256)
      // Assuming price in DB has 8 decimals, we don't need to multiply
      const priceBN = BigInt(Math.round(parseFloat(row.price) * 1e8))

      processedData[assetSymbol].push({
        price: Number(priceBN / BigInt(1e8)),
        timestamp: Math.floor(new Date(row.timestamp).getTime() / 1000),
      })
    }

    const outputPath = path.join(__dirname, "prices.json")
    fs.writeFileSync(outputPath, JSON.stringify(processedData, null, 2))

    console.log(`Data successfully processed and saved to ${outputPath}`)
  } catch (error) {
    console.error("Error processing data:", error)
  } finally {
    await client.end()
    console.log("Database connection closed.")
  }
}

processData()
