import { AbiCoder } from "ethers"
import fs from "fs"

const strategiesUrl = "./out/Strategies.t.sol/StrategiesTest.json"

function reportAbiType() {
  const strategies = JSON.parse(fs.readFileSync(strategiesUrl, "utf8"))
  return strategies.abi.find((abi: any) => abi.name === "generateReport")
    .outputs
}

function main() {
  const encodedData = process.argv[2]
  if (!encodedData) {
    console.error("Please provide ABI-encoded data as an argument.")
    process.exit(1)
  }

  try {
    const abiCoder = new AbiCoder()
    const decoded = abiCoder.decode(reportAbiType(), encodedData)

    const report = decoded

    const jsonString = JSON.stringify(
      report,
      (key, value) => (typeof value === "bigint" ? value.toString() : value),
      2
    )

    console.log(jsonString)
  } catch (error) {
    console.error("Error decoding data:", error)
    process.exit(1)
  }
}

main()
