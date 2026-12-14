package org.lhdc.qualitytest;

/** Supported PCM pairs, not independent unions of rate and depth capabilities. */
final class FormatOptions {
    static final int[] RATES = {1, 2, 4, 8}; // 44.1, 48, 88.2, 96 kHz
    static final int[] DEPTHS = {1, 2}; // 16, 24 bit
    static int pair(int rate, int bits) {
        for (int r=0;r<RATES.length;r++)
            for (int d=0;d<DEPTHS.length;d++)
                if (RATES[r]==rate && DEPTHS[d]==bits) return 1 << (r*DEPTHS.length+d);
        return 0;
    }
    static int fromCapability(int rates, int depths, int channels, int currentChannel) {
        if (currentChannel<=0 || (channels & currentChannel)==0) return 0;
        int mask=0;
        for(int rate:RATES) for(int bits:DEPTHS)
            if ((rates&rate)!=0 && (depths&bits)!=0) mask |= pair(rate,bits);
        return mask;
    }
    static boolean allows(int mask,int rate,int bits) { return (mask&pair(rate,bits))!=0; }
    static int depthMask(int mask,int rate) {
        int result=0;
        for(int bits:DEPTHS) if(allows(mask,rate,bits)) result |= bits;
        return result;
    }
}
