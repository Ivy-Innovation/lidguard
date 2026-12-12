//! WMI: thermal zones (the performance counter class, and the ACPI class with trip points, which needs elevation),
//! the processor's performance limit and utility, and any other class the probe lists.

use std::collections::HashMap;

use wmi::{Variant, WMIConnection};

use crate::zone_key;

pub type Row = HashMap<String, Variant>;

/// Connections to `root\cimv2` and `root\wmi`, opened once.
pub struct Wmi {
    cimv2: Result<WMIConnection, String>,
    root_wmi: Result<WMIConnection, String>,
}

impl Default for Wmi {
    fn default() -> Self {
        Self::new()
    }
}

impl Wmi {
    pub fn new() -> Self {
        Wmi {
            cimv2: WMIConnection::new().map_err(|e| e.to_string()),
            root_wmi: WMIConnection::with_namespace_path("root\\wmi").map_err(|e| e.to_string()),
        }
    }

    /// Rows of a query in `root\cimv2`.
    pub fn cimv2(&self, q: &str) -> Result<Vec<Row>, String> {
        let c = self.cimv2.as_ref().map_err(|e| e.clone())?;
        c.raw_query(q).map_err(|e| e.to_string())
    }

    /// Rows of a query in `root\wmi`.
    pub fn root_wmi(&self, q: &str) -> Result<Vec<Row>, String> {
        let c = self.root_wmi.as_ref().map_err(|e| e.clone())?;
        c.raw_query(q).map_err(|e| e.to_string())
    }
}

/// A whole number from a WMI value; 64-bit counters arrive as strings.
pub fn num(v: Option<&Variant>) -> Option<i64> {
    match v? {
        Variant::I1(n) => Some(*n as i64),
        Variant::I2(n) => Some(*n as i64),
        Variant::I4(n) => Some(*n as i64),
        Variant::I8(n) => Some(*n),
        Variant::UI1(n) => Some(*n as i64),
        Variant::UI2(n) => Some(*n as i64),
        Variant::UI4(n) => Some(*n as i64),
        Variant::UI8(n) => i64::try_from(*n).ok(),
        Variant::R4(n) => Some(*n as i64),
        Variant::R8(n) => Some(*n as i64),
        Variant::Bool(b) => Some(*b as i64),
        Variant::String(s) => s.trim().parse().ok(),
        _ => None,
    }
}

pub fn text(v: Option<&Variant>) -> Option<String> {
    match v? {
        Variant::String(s) => Some(s.clone()),
        other => num(Some(other)).map(|n| n.to_string()),
    }
}

pub fn nums(v: Option<&Variant>) -> Vec<i64> {
    match v {
        Some(Variant::Array(items)) => items.iter().filter_map(|i| num(Some(i))).collect(),
        other => num(other).into_iter().collect(),
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ZoneCounter {
    pub key: String,
    pub name: String,
    /// Tenths of a kelvin: the high-precision counter where there is one, else the whole-kelvin one times ten.
    pub deci_kelvin: Option<i64>,
    pub high_precision: bool,
    pub passive_limit_pct: Option<i64>,
    pub throttle_reasons: Option<i64>,
}

/// The Thermal Zone Information counter, readable without elevation.
pub fn zone_counters(w: &Wmi) -> Result<Vec<ZoneCounter>, String> {
    let rows = w.cimv2("SELECT * FROM Win32_PerfFormattedData_Counters_ThermalZoneInformation")?;
    Ok(rows
        .iter()
        .map(|r| {
            let name = text(r.get("Name")).unwrap_or_default();
            let hp = num(r.get("HighPrecisionTemperature")).filter(|v| *v > 0);
            let whole = num(r.get("Temperature")).filter(|v| *v > 0);
            ZoneCounter {
                key: zone_key(&name),
                name,
                deci_kelvin: hp.or(whole.map(|k| k * 10)),
                high_precision: hp.is_some(),
                passive_limit_pct: num(r.get("PercentPassiveLimit")),
                throttle_reasons: num(r.get("ThrottleReasons")),
            }
        })
        .collect())
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct AcpiZone {
    pub key: String,
    pub name: String,
    pub deci_kelvin: Option<i64>,
    pub passive_dk: Option<i64>,
    pub critical_dk: Option<i64>,
    pub active_dk: Vec<i64>,
}

/// `MSAcpi_ThermalZoneTemperature`, with the trip points. Needs elevation.
pub fn acpi_zones(w: &Wmi) -> Result<Vec<AcpiZone>, String> {
    let rows = w.root_wmi("SELECT * FROM MSAcpi_ThermalZoneTemperature")?;
    Ok(rows
        .iter()
        .map(|r| {
            let name = text(r.get("InstanceName")).unwrap_or_default();
            AcpiZone {
                key: zone_key(&name),
                name,
                deci_kelvin: num(r.get("CurrentTemperature")).filter(|v| *v > 0),
                passive_dk: num(r.get("PassiveTripPoint")).filter(|v| *v > 0),
                critical_dk: num(r.get("CriticalTripPoint")).filter(|v| *v > 0),
                active_dk: nums(r.get("ActiveTripPoint")).into_iter().filter(|v| *v > 0).collect(),
            }
        })
        .collect())
}

#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Processor {
    pub utility_pct: Option<i64>,
    pub performance_pct: Option<i64>,
    pub limit_pct: Option<i64>,
    pub frequency_mhz: Option<i64>,
}

/// Processor Information, `_Total`.
pub fn processor(w: &Wmi) -> Result<Processor, String> {
    let rows = w.cimv2(
        "SELECT PercentProcessorUtility, PercentProcessorPerformance, PercentPerformanceLimit, ProcessorFrequency \
         FROM Win32_PerfFormattedData_Counters_ProcessorInformation WHERE Name = '_Total'",
    )?;
    let r = rows.first().ok_or("no _Total row")?;
    Ok(Processor {
        utility_pct: num(r.get("PercentProcessorUtility")),
        performance_pct: num(r.get("PercentProcessorPerformance")),
        limit_pct: num(r.get("PercentPerformanceLimit")),
        frequency_mhz: num(r.get("ProcessorFrequency")),
    })
}

/// This boot, named from Windows' last boot time (`boot-20261212083015`): a restart, a forced update restart
/// included, gives a new name.
pub fn boot_id(w: &Wmi) -> Option<String> {
    let rows = w.cimv2("SELECT LastBootUpTime FROM Win32_OperatingSystem").ok()?;
    let raw = text(rows.first()?.get("LastBootUpTime"))?;
    let digits: String = raw.chars().take_while(|c| *c != '.').filter(|c| c.is_ascii_digit()).collect();
    (digits.len() >= 12).then(|| format!("boot-{digits}"))
}
