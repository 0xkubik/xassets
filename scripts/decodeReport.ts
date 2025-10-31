import { AbiCoder } from "ethers"
import fs from "fs"

const strategiesUrl = "./out/Strategies.t.sol/StrategiesTest.json"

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

    const jsonString = JSON.stringify(reportObject, null, 2)

    const t = JSON.parse(jsonString)
  } catch (error) {
    console.error("Error decoding data:", error)
    process.exit(1)
  }
}

main()
