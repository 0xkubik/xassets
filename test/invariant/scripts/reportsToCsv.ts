import fs from "fs"
import path from "path"

const reportsDir = path.join(__dirname, "../reports/json")
const reportsDirOutput = path.join(__dirname, "../reports/csv")

interface Report {
  strategyParams: {
    params: {
      minHealthFactor: string
      optimalHealthFactor: string
      liquidationRatio: string
      interestRate: string
      maxLeverage: string
      timeToGetBackToOptimal: string
    }
    swapFee: string
    rewarderFee: string
    burntAtSwap: string
    name: string
  }
  strategyData: {
    globalCounter: string
    cumulativeCollateralTVL: string
    cumulativeSyntheticAssetsTVL: string
    cumulativePricePerShareDelta: string
    counters: {
      borrow: string
      repay: string
      supply: string
      withdraw: string
      swap: string
      skipTime: string
      liquidate: string
    }
    cumulativeAmount: {
      borrow: string
      repay: string
      supply: string
      withdraw: string
      swap: string
      skipTime: string
      liquidate: string
    }
  }
  additionalData: {
    secondsPassed: string
    protocolRevenue: string
    liquidityProviderRevenue: string
    hfThreshold: string
    hfUnrecoverableThreshold: string
    pps: string
  }
}

function flattenObject(obj: any, prefix = ""): Record<string, string> {
  const flat: Record<string, string> = {}
  for (const [key, value] of Object.entries(obj)) {
    const newKey = prefix ? `${prefix}_${key}` : key
    if (typeof value === "object" && value !== null) {
      Object.assign(flat, flattenObject(value, newKey))
    } else {
      flat[newKey] = value as string
    }
  }
  return flat
}

function main() {
  if (!fs.existsSync(reportsDir)) {
    console.error(`Reports directory does not exist: ${reportsDir}`)
    process.exit(1)
  }

  const reportFiles = fs
    .readdirSync(reportsDir)
    .filter((f) => f.endsWith(".json"))

  for (const file of reportFiles) {
    const filePath = path.join(reportsDir, file)
    const fileContent = fs.readFileSync(filePath, "utf8")
    const reports: Report[] = JSON.parse(fileContent)

    if (reports.length === 0) {
      console.log(`No data in report file: ${file}. Skipping.`)
      continue
    }

    const firstReport = reports[0]
    const strategyName = firstReport.strategyParams.name
    const outputCsvPath = path.join(reportsDirOutput, `${strategyName}.csv`)

    // Part 1: Strategy Parameters
    let csvContent = "Parameter,Value\n"
    const flatParams = flattenObject(firstReport.strategyParams)
    for (const [key, value] of Object.entries(flatParams)) {
      csvContent += `${key},${value}\n`
    }

    // Separator
    csvContent += "\n"

    // Part 2: Main Data Table
    const dynamicData = reports.map((r) => ({
      ...r.strategyData,
      ...r.additionalData,
    }))
    const flatDynamicData = dynamicData.map((d) => flattenObject(d))

    const headers = Object.keys(flatDynamicData[0])
    csvContent += headers.join(",") + "\n"

    for (const report of flatDynamicData) {
      const row = headers.map((header) => report[header]).join(",")
      csvContent += row + "\n"
    }

    fs.writeFileSync(outputCsvPath, csvContent)
    console.log(
      `Successfully generated CSV for strategy ${strategyName} at: ${outputCsvPath}`
    )
  }

  if (reportFiles.length === 0) {
    console.log("No report files found to process.")
  }
}

main()
