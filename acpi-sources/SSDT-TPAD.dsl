DefinitionBlock ("", "SSDT", 2, "TBOOK", "TPADGPIO", 0x00000000)
{
    External (_SB_.PC00.I2C0.TPAD, DeviceObj)
    External (_SB_.PC00.I2C0.TPAD.XCRS, MethodObj)
    External (_SB_.PC00.I2C0.TPAD.SBFB, BuffObj)
    External (_SB_.PC00.I2C0.TPAD.SBFG, BuffObj)

    Scope (_SB.PC00.I2C0.TPAD)
    {
        Method (_CRS, 0, Serialized)
        {
            Local0 = XCRS ()
            If (_OSI ("Darwin"))
            {
                Return (ConcatenateResTemplate (SBFB, SBFG))
            }

            Return (Local0)
        }
    }
}
