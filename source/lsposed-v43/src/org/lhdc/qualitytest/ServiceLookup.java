package org.lhdc.qualitytest;
import java.lang.reflect.Method;
import java.lang.reflect.Field;
import java.lang.reflect.Modifier;
import java.util.Optional;

/** Resolve the currently started profile on each request; do not retain stale service objects. */
final class ServiceLookup {
    static Method method(Class<?> c,String name,Class<?>... args) throws NoSuchMethodException {
        for(Class<?> k=c;k!=null;k=k.getSuperclass()) {
            try { Method m=k.getDeclaredMethod(name,args);m.setAccessible(true);return m; }
            catch(NoSuchMethodException ignored) {}
        }
        Method m=c.getMethod(name,args);m.setAccessible(true);return m;
    }
    static Object a2dp(ClassLoader loader, Class<?> svc) throws Exception {
        Method legacy=null;
        try { legacy=method(svc,"getA2dpService"); } catch(NoSuchMethodException ignored) {}
        if(legacy!=null && Modifier.isStatic(legacy.getModifiers())) return checked(svc,legacy.invoke(null));
        Class<?> adapter=Class.forName("com.android.bluetooth.btservice.AdapterService",false,loader);
        Object instance=adapterInstance(adapter);
        if(instance==null) return null;
        Method getter=null;
        try { getter=method(adapter,"getA2dpService"); } catch(NoSuchMethodException ignored) {}
        if(getter!=null) return checked(svc,getter.invoke(instance));
        // A2DP is profile ID 2. The typed started-profile accessor is used by newer AOSP.
        try { getter=method(adapter,"getStartedProfile",int.class,Class.class); }
        catch(NoSuchMethodException ignored) {}
        if(getter!=null) return checked(svc,getter.invoke(instance,2,svc));
        throw new NoSuchMethodException("AdapterService A2DP profile accessor");
    }
    private static Object adapterInstance(Class<?> adapter) throws Exception {
        for(String name:new String[]{"deprecatedGetAdapterService","getAdapterService","getService"}) {
            Method m;
            try { m=method(adapter,name); } catch(NoSuchMethodException ignored) {continue;}
            if(Modifier.isStatic(m.getModifiers()) && adapter.isAssignableFrom(m.getReturnType())) return m.invoke(null);
        }
        Field f=adapter.getDeclaredField("sAdapterService");
        if(!Modifier.isStatic(f.getModifiers()) || !adapter.isAssignableFrom(f.getType())) throw new NoSuchFieldException("AdapterService singleton");
        f.setAccessible(true);return f.get(null);
    }
    private static Object checked(Class<?> svc,Object value) {
        if(value instanceof Optional) value=((Optional<?>)value).orElse(null);
        if(value==null || svc.isInstance(value)) return value;
        throw new IllegalStateException("Unexpected A2DP profile type: "+value.getClass().getName());
    }
}
