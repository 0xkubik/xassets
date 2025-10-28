import * as fs from "fs"
import * as path from "path"

const csvDir = __dirname
const outputDir = path.join(__dirname, "..")

// Define the structure for the price data objects
type PriceData = { [symbol: string]: { price: number; timestamp: number }[] }

const prices5y: PriceData = {}
const prices10y: PriceData = {}
const prices15y: PriceData = {}

// Calculate the timestamp boundaries from today's date
const now = new Date()
const fiveYearsAgoTimestamp =
  new Date(now.getFullYear() - 5, now.getMonth(), now.getDate()).getTime() /
  1000
const tenYearsAgoTimestamp =
  new Date(now.getFullYear() - 10, now.getMonth(), now.getDate()).getTime() /
  1000
const fifteenYearsAgoTimestamp =
  new Date(now.getFullYear() - 15, now.getMonth(), now.getDate()).getTime() /
  1000

console.log(`Processing data for the following periods:`)
console.log(
  `- 5 years: since ${new Date(fiveYearsAgoTimestamp * 1000).toDateString()}`
)
console.log(
  `- 10 years: since ${new Date(tenYearsAgoTimestamp * 1000).toDateString()}`
)
console.log(
  `- 15 years: since ${new Date(
    fifteenYearsAgoTimestamp * 1000
  ).toDateString()}`
)
console.log("---")

fs.readdir(csvDir, (err, files) => {
  if (err) {
    console.error("Error reading directory:", err)
    return
  }

  const csvFiles = files.filter(
    (file) => path.extname(file).toLowerCase() === ".csv"
  )

  csvFiles.forEach((file) => {
    const symbol = file.split("_")[0].toLowerCase()

    // Initialize arrays for the symbol in each time-range object
    prices5y[symbol] = []
    prices10y[symbol] = []
    prices15y[symbol] = []

    const filePath = path.join(csvDir, file)
    const fileContent = fs.readFileSync(filePath, "utf8")
    const lines = fileContent.split("\n").slice(1)

    lines.forEach((line) => {
      if (!line) return
      const columns = line.split(";")
      const timestampStr = columns[0].replace(/"/g, "")
      const priceStr = columns[1]

      if (timestampStr && priceStr) {
        const timestamp = Math.floor(new Date(timestampStr).getTime() / 1000)
        const price = parseFloat(priceStr)

        if (!isNaN(timestamp) && !isNaN(price) && price > 0) {
          // Multiply price by 1e8 and round to the nearest integer
          const priceInt = Math.round(price * 1e8)
          const dataPoint = { price: priceInt, timestamp: timestamp }

          // Add the data point to each relevant time-range object
          if (timestamp >= fifteenYearsAgoTimestamp) {
            prices15y[symbol].push(dataPoint)
          }
          if (timestamp >= tenYearsAgoTimestamp) {
            prices10y[symbol].push(dataPoint)
          }
          if (timestamp >= fiveYearsAgoTimestamp) {
            prices5y[symbol].push(dataPoint)
          }
        }
      }
    })

    console.log(
      `Processed for ${symbol.toUpperCase()}: ` +
        `${prices15y[symbol].length} (15y), ` +
        `${prices10y[symbol].length} (10y), ` +
        `${prices5y[symbol].length} (5y) records.`
    )
  })

  // Write the three separate JSON files to the parent directory
  fs.writeFileSync(
    path.join(outputDir, "prices_15y.json"),
    JSON.stringify(prices15y, null, 2)
  )
  console.log(`\nSuccessfully wrote 15-year price data to prices_15y.json`)

  fs.writeFileSync(
    path.join(outputDir, "prices_10y.json"),
    JSON.stringify(prices10y, null, 2)
  )
  console.log(`Successfully wrote 10-year price data to prices_10y.json`)

  fs.writeFileSync(
    path.join(outputDir, "prices_5y.json"),
    JSON.stringify(prices5y, null, 2)
  )
  console.log(`Successfully wrote 5-year price data to prices_5y.json`)
})
