package org.lhdc.qualitytest;
public final class FormatOptionsTest {
    static void check(boolean ok,String msg){if(!ok)throw new AssertionError(msg);}
    public static void main(String[] args){
        int mask=FormatOptions.fromCapability(3,1,2,2)|FormatOptions.fromCapability(8,2,2,2);
        check(FormatOptions.allows(mask,1,1),"44.1/16");
        check(FormatOptions.allows(mask,2,1),"48/16");
        check(FormatOptions.allows(mask,8,2),"96/24");
        check(!FormatOptions.allows(mask,8,1),"no false union 96/16");
        check(!FormatOptions.allows(mask,2,2),"no false union 48/24");
        check(!FormatOptions.allows(mask,32,2),"no 192");
        check(!FormatOptions.allows(mask,3,1),"no multi-rate");
        check(!FormatOptions.allows(mask,1,4),"no 32 bit");
        check(FormatOptions.depthMask(mask,8)==2,"96 depth mask");
        check(FormatOptions.fromCapability(15,3,1,2)==0,"wrong channel");
        check(FormatOptions.fromCapability(63,7,2,2)==255,"restrict advertised formats");
        check(FormatOptions.depthMask(0,1)==0,"missing caps");
        System.out.println("PCM capability tests passed");
    }
}
