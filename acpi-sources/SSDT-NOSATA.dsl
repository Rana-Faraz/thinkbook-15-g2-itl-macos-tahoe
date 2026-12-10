DefinitionBlock ("", "SSDT", 2, "TBOOK", "NOSATA", 0x00000000)
{
    External (_SB_.PC00.SAT0, DeviceObj)

    Scope (_SB.PC00.SAT0)
    {
        Method (_STA, 0, NotSerialized)
        {
            If (_OSI ("Darwin"))
            {
                Return (Zero)
            }

            Return (0x0F)
        }
    }
}
