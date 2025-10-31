import { AbiCoder } from "ethers"
import fs from "fs"
import path from "path"

const strategiesUrl = "./out/Strategies.t.sol/StrategiesTest.json"
const reportsDir = "./test/invariant/reports/json"

function reportAbiType() {
  const strategies = JSON.parse(fs.readFileSync(strategiesUrl, "utf8"))
  return strategies.abi.find((abi: any) => abi.name === "generateReport")
    .outputs
}

function abiResultToObject(abiComponents: any[], resultData: any): any {
  const obj: { [key: string]: any } = {}

  abiComponents.forEach((component, i) => {
    const value = resultData[i]
    const name = component.name

    if (component.type.endsWith("[]")) {
      if (component.type === "tuple[]") {
        obj[name] = value.map((item: any) =>
          abiResultToObject(component.components, item)
        )
      } else {
        obj[name] = value.map((item: any) =>
          typeof item === "bigint" ? item.toString() : item
        )
      }
    } else if (component.type === "tuple") {
      obj[name] = abiResultToObject(component.components, value)
    } else {
      obj[name] = typeof value === "bigint" ? value.toString() : value
    }
  })
  return obj
}

function main() {
  const encodedData = process.argv[2]
  if (!encodedData) {
    console.error("Please provide ABI-encoded data as an argument.")
    process.exit(1)
  }

  try {
    const abiCoder = new AbiCoder()
    const outputsAbi = reportAbiType()
    const decoded = abiCoder.decode(outputsAbi, encodedData)

    const reportResult = decoded[0]
    const reportAbi = outputsAbi[0]

    const reportObject = abiResultToObject(reportAbi.components, reportResult)

    const strategyName = reportObject.strategyParams.name
    if (!strategyName) {
      console.error("Could not find strategy name in report data.")
      process.exit(1)
    }

    if (!fs.existsSync(reportsDir)) {
      fs.mkdirSync(reportsDir, { recursive: true })
    }

    const filePath = path.join(reportsDir, `${strategyName}.json`)
    let reports: any[] = []

    if (fs.existsSync(filePath)) {
      const fileContent = fs.readFileSync(filePath, "utf8")
      if (fileContent) {
        reports = JSON.parse(fileContent)
      }
    }

    // Check if an identical report already exists to prevent duplicates
    const reportString = JSON.stringify(reportObject)
    const isDuplicate = reports.some(
      (existingReport) => JSON.stringify(existingReport) === reportString
    )

    if (!isDuplicate) {
      reports.push(reportObject)
      fs.writeFileSync(filePath, JSON.stringify(reports, null, 2))
      console.log(`Report for strategy '${strategyName}' saved to ${filePath}`)
    } else {
      console.log(
        `Duplicate report for strategy '${strategyName}' detected. Skipping save.`
      )
    }
  } catch (error) {
    console.error("Error decoding data:", error)
    process.exit(1)
  }
}

main()
