import { AbiCoder } from "ethers"
import fs from "fs"
import path from "path"

const strategiesUrl = "./out/Strategies.t.sol/StrategiesTest.json"
// one folder per run, named by RUN_ID (set by run_simulations.sh), so runs never overwrite each other
const reportsDir = path.join("./test/invariant/reports/json", process.env.RUN_ID ?? "default")

function reportAbiType() {
  const strategies = JSON.parse(fs.readFileSync(strategiesUrl, "utf8"))
  return strategies.abi.find((abi: any) => abi.name === "getReport").outputs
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
    const outputsAbi = reportAbiType()
    const decoded = new AbiCoder().decode(outputsAbi, encodedData)

    const reportResult = decoded[0]
    const reportAbi = outputsAbi[0]

    const reportObject = abiResultToObject(reportAbi.components, reportResult)

    const strategyName = reportObject.summary.strategyParams.name
    if (!strategyName) {
      console.error("Could not find strategy name in report data.")
      process.exit(1)
    }

    if (!fs.existsSync(reportsDir)) {
      fs.mkdirSync(reportsDir, { recursive: true })
    }

    // one report per strategy and run: a rerun with the same RUN_ID replaces the previous result
    const filePath = path.join(reportsDir, `${strategyName}.json`)
    fs.writeFileSync(filePath, JSON.stringify([reportObject], null, 2))
    console.log(`Report for strategy '${strategyName}' saved to ${filePath}`)
  } catch (error) {
    console.error("Error decoding data:", error)
    process.exit(1)
  }
}

main()
