DefinitionBlock ("", "SSDT", 2, "S0IX", "LIDWAKE", 0x00000000)
{
    External (_SB_.PC00.LPCB.LID0, DeviceObj)

    Scope (\_SB.PC00.LPCB.LID0)
    {
        Method (_PRW, 0, NotSerialized)
        {
            If (_OSI ("Darwin"))
            {
                Return (Package (0x02) { 0x6E, 0x03 })
            }

            Return (Package (0x02) { 0x6E, Zero })
        }
    }
}
