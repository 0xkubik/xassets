import * as fs from "fs"
import * as path from "path"

const csvDir = "../oracle-data/csv"
const outputDir = path.join(__dirname, "../oracle-data")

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

const addDataPointToBuckets = (
  symbol: string,
  dataPoint: { price: number; timestamp: number }
) => {
  // Add the data point to each relevant time-range object
  if (dataPoint.timestamp >= fifteenYearsAgoTimestamp) {
    prices15y[symbol].push(dataPoint)
  }
  if (dataPoint.timestamp >= tenYearsAgoTimestamp) {
    prices10y[symbol].push(dataPoint)
  }
  if (dataPoint.timestamp >= fiveYearsAgoTimestamp) {
    prices5y[symbol].push(dataPoint)
  }
}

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
    const lines = fileContent.split("\n").slice(1) // Assuming lines are sorted by date

    const allDataPoints: { price: number; timestamp: number }[] = []

    lines.forEach((line) => {
      if (!line) return
      const columns = line.split(";")
      const timestampStr = columns[0].replace(/"/g, "")
      const priceStr = columns[1]

      if (timestampStr && priceStr) {
        const timestamp = Math.floor(new Date(timestampStr).getTime() / 1000)
        const price = parseFloat(priceStr)

        if (!isNaN(timestamp) && !isNaN(price) && price > 0) {
          const priceInt = Math.round(price * 1e8)
          allDataPoints.push({ price: priceInt, timestamp: timestamp })
        }
      }
    })

    // Sort by timestamp to ensure correct order for interpolation
    allDataPoints.sort((a, b) => a.timestamp - b.timestamp)

    let previousDataPoint: { price: number; timestamp: number } | null = null

    allDataPoints.forEach((currentDataPoint) => {
      if (previousDataPoint) {
        const timeDiffSeconds =
          currentDataPoint.timestamp - previousDataPoint.timestamp
        const priceDiff = currentDataPoint.price - previousDataPoint.price
        const daysDiff = Math.round(timeDiffSeconds / (60 * 60 * 24))

        if (daysDiff > 1) {
          for (let i = 1; i < daysDiff; i++) {
            const interpolatedTimestamp =
              previousDataPoint.timestamp + i * 60 * 60 * 24
            const interpolatedPrice = Math.round(
              previousDataPoint.price + (priceDiff * i) / daysDiff
            )
            const interpolatedDataPoint = {
              price: interpolatedPrice,
              timestamp: interpolatedTimestamp,
            }
            addDataPointToBuckets(symbol, interpolatedDataPoint)
          }
        }
      }

      // Add the original data point from the CSV
      addDataPointToBuckets(symbol, currentDataPoint)
      previousDataPoint = currentDataPoint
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
