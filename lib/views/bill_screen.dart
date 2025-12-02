import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:news_app/theme/energy_theme.dart';
import 'package:news_app/services/bill_calculator.dart';

class BillScreen extends StatefulWidget {
  const BillScreen({Key? key}) : super(key: key);

  @override
  State<BillScreen> createState() => _BillScreenState();
}

class _BillScreenState extends State<BillScreen> {
  final DatabaseReference _database = FirebaseDatabase.instanceFor(
      app: Firebase.app(),
      databaseURL: 'https://esp32energymonitor-934bb-default-rtdb.firebaseio.com'
  ).ref('energyMonitor');
  
  // Note: Using IESCO tariff calculator for consistent bill calculation
  
  // Monthly tracking keys
  static const String _lastMonthEnergyKey = 'lastMonthEnergyKWh';
  static const String _lastMonthStartKey = 'lastMonthStartTimestamp';
  static const String _currentMonthStartKey = 'currentMonthStartTimestamp';
  static const String _energyAtMonthStartKey = 'energyAtMonthStart';
  static const String _monthlyHistoryKey = 'monthlyEnergyHistory';
  
  // Cached values
  double _lastMonthEnergy = 0.0;
  double _energyAtMonthStart = 0.0;
  int _currentMonth = DateTime.now().month;
  int _currentYear = DateTime.now().year;
  
  // Monthly history for last 3 months
  List<Map<String, dynamic>> _monthlyHistory = [];

  @override
  void initState() {
    super.initState();
    _loadMonthlyTracking();
  }

  Future<void> _loadMonthlyTracking() async {
    final prefs = await SharedPreferences.getInstance();
    _lastMonthEnergy = prefs.getDouble(_lastMonthEnergyKey) ?? 0.0;
    _energyAtMonthStart = prefs.getDouble(_energyAtMonthStartKey) ?? 0.0;
    
    // Load monthly history
    final String? historyJson = prefs.getString(_monthlyHistoryKey);
    if (historyJson != null) {
      final List<dynamic> decoded = jsonDecode(historyJson);
      _monthlyHistory = decoded.cast<Map<String, dynamic>>().toList();
    }
    
    // Check if we're in a new month
    DateTime now = DateTime.now();
    int lastStoredMonth = prefs.getInt(_currentMonthStartKey) ?? now.month;
    int lastStoredYear = prefs.getInt(_lastMonthStartKey) ?? now.year;
    
    if (now.month != lastStoredMonth || now.year != lastStoredYear) {
      // New month detected - save previous month's data to history
      if (_energyAtMonthStart > 0) {
        double previousTotalEnergy = prefs.getDouble('previousTotalEnergy') ?? 0.0;
        double lastMonthConsumption = previousTotalEnergy - _energyAtMonthStart;
        
        if (lastMonthConsumption > 0) {
          // Add to monthly history
          _monthlyHistory.add({
            'month': lastStoredMonth,
            'year': lastStoredYear,
            'energy': lastMonthConsumption,
            'bill': BillCalculator.calculateIESCOBill(lastMonthConsumption),
          });
          
          // Keep only last 3 months
          if (_monthlyHistory.length > 3) {
            _monthlyHistory.removeAt(0);
          }
          
          // Save updated history
          await prefs.setString(_monthlyHistoryKey, jsonEncode(_monthlyHistory));
        }
        
        _lastMonthEnergy = lastMonthConsumption;
      }
      
      await prefs.setDouble(_lastMonthEnergyKey, _lastMonthEnergy);
      await prefs.setDouble('previousTotalEnergy', _energyAtMonthStart);
      await prefs.setInt(_currentMonthStartKey, now.month);
      await prefs.setInt(_lastMonthStartKey, now.year);
      
      setState(() {
        _currentMonth = now.month;
        _currentYear = now.year;
      });
    }
  }

  Future<void> _updateMonthlyTracking(double currentTotalEnergy) async {
    final prefs = await SharedPreferences.getInstance();
    DateTime now = DateTime.now();
    int storedMonth = prefs.getInt(_currentMonthStartKey) ?? now.month;
    int storedYear = prefs.getInt(_lastMonthStartKey) ?? now.year;
    
    // If new month, save previous month's data to history
    if (now.month != storedMonth || now.year != storedYear) {
      double previousEnergyAtStart = prefs.getDouble(_energyAtMonthStartKey) ?? 0.0;
      if (previousEnergyAtStart > 0) {
        double lastMonthConsumption = currentTotalEnergy - previousEnergyAtStart;
        await prefs.setDouble(_lastMonthEnergyKey, lastMonthConsumption);
        
        // Add to monthly history
        _monthlyHistory.add({
          'month': storedMonth,
          'year': storedYear,
          'energy': lastMonthConsumption,
          'bill': BillCalculator.calculateIESCOBill(lastMonthConsumption),
        });
        
        // Keep only last 3 months
        if (_monthlyHistory.length > 3) {
          _monthlyHistory.removeAt(0);
        }
        
        // Save updated history
        await prefs.setString(_monthlyHistoryKey, jsonEncode(_monthlyHistory));
      }
      
      // Update for new month
      await prefs.setDouble(_energyAtMonthStartKey, currentTotalEnergy);
      await prefs.setInt(_currentMonthStartKey, now.month);
      await prefs.setInt(_lastMonthStartKey, now.year);
      await prefs.setDouble('previousTotalEnergy', currentTotalEnergy);
      
      setState(() {
        _energyAtMonthStart = currentTotalEnergy;
        _currentMonth = now.month;
        _currentYear = now.year;
        if (previousEnergyAtStart > 0) {
          _lastMonthEnergy = currentTotalEnergy - previousEnergyAtStart;
        }
      });
    } else {
      // Same month - just ensure energy at start is stored
      double storedEnergyAtStart = prefs.getDouble(_energyAtMonthStartKey) ?? 0.0;
      if (storedEnergyAtStart == 0) {
        await prefs.setDouble(_energyAtMonthStartKey, currentTotalEnergy);
        await prefs.setDouble('previousTotalEnergy', currentTotalEnergy);
        setState(() {
          _energyAtMonthStart = currentTotalEnergy;
        });
      } else {
        // Update previousTotalEnergy for tracking
        await prefs.setDouble('previousTotalEnergy', currentTotalEnergy);
      }
    }
  }

  // Calculate average consumption from last 3 months
  double _calculateAverageConsumption() {
    if (_monthlyHistory.isEmpty) return 0.0;
    double total = 0.0;
    for (var month in _monthlyHistory) {
      total += (month['energy'] as num).toDouble();
    }
    return total / _monthlyHistory.length;
  }

  // Predict next month's consumption based on last 3 months
  double _predictNextMonthConsumption() {
    if (_monthlyHistory.isEmpty) {
      // If no history, use current month's projection
      return 0.0; // Will be calculated from current usage
    }
    
    // Calculate average from last 3 months
    double average = _calculateAverageConsumption();
    
    // If we have 3 months, use trend analysis (weighted average with recent months having more weight)
    if (_monthlyHistory.length >= 3) {
      // Weighted average: most recent month gets 50%, second gets 30%, third gets 20%
      double weighted = 0.0;
      for (int i = 0; i < _monthlyHistory.length; i++) {
        double weight = i == _monthlyHistory.length - 1 ? 0.5 
                       : i == _monthlyHistory.length - 2 ? 0.3 
                       : 0.2;
        weighted += ((_monthlyHistory[i]['energy'] as num).toDouble()) * weight;
      }
      return weighted;
    }
    
    return average;
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final gradientColors = isDark
        ? EnergyTheme.darkGradient.colors
        : [
      EnergyTheme.primaryCyan,
      EnergyTheme.primaryCyan,
      const Color(0xffFFFFFF),
    ];
    final cardColor = isDark ? const Color(0xFF1E1E1E) : Colors.white;
    final textColor = isDark ? Colors.white : Colors.black87;
    final subTextColor = isDark ? Colors.grey.shade400 : Colors.grey.shade700;

    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: gradientColors,
        ),
      ),
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          title: GestureDetector(
            onLongPress: () => _showTestDataDialog(context, isDark, cardColor, textColor),
            child: Text(
              "Energy Bill",
              style: TextStyle(
                fontWeight: FontWeight.bold,
                color: isDark ? Colors.white : Colors.black,
                fontSize: 20,
              ),
            ),
          ),
          centerTitle: true,
          backgroundColor: Colors.transparent,
          elevation: 0,
          iconTheme: IconThemeData(color: isDark ? Colors.white : Colors.black),
          actions: [
            IconButton(
              icon: Icon(
                Icons.settings_outlined,
                color: isDark ? Colors.white : Colors.black,
              ),
              tooltip: 'Set Test Data',
              onPressed: () => _showTestDataDialog(context, isDark, cardColor, textColor),
            ),
          ],
        ),
        body: StreamBuilder<DatabaseEvent>(
          stream: _database.onValue,
          builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return Center(
              child: CircularProgressIndicator(
                color: EnergyTheme.primaryCyan,
              ),
            );
          }

          if (snapshot.hasError || !snapshot.hasData || snapshot.data?.snapshot.value == null) {
            return Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.error_outline, size: 64, color: subTextColor),
                  const SizedBox(height: 16),
                  Text(
                    "Connecting to Device...",
                    style: TextStyle(color: subTextColor, fontSize: 16),
                  ),
                ],
              ),
            );
          }

          Map data = Map<dynamic, dynamic>.from(snapshot.data!.snapshot.value as Map);
          double totalEnergy = double.tryParse(data["totalEnergyKWh"]?.toString() ?? "0") ?? 0.0;
          double currentPower = double.tryParse(data["power"]?.toString() ?? "0") ?? 0.0;

          // Update monthly tracking (async - will update state on next rebuild)
          _updateMonthlyTracking(totalEnergy);
          
          // Calculate current month's consumption so far
          DateTime now = DateTime.now();
          DateTime firstOfCurrentMonth = DateTime(now.year, now.month, 1);
          DateTime firstOfNextMonth = now.month == 12
              ? DateTime(now.year + 1, 1, 1)
              : DateTime(now.year, now.month + 1, 1);

          int daysElapsed = now.difference(firstOfCurrentMonth).inDays + 1;
          int daysInMonth = firstOfNextMonth.difference(firstOfCurrentMonth).inDays;
          int daysRemaining = daysInMonth - daysElapsed;

          // Calculate current month's consumption so far
          double currentMonthEnergySoFar = _energyAtMonthStart > 0 
              ? (totalEnergy - _energyAtMonthStart).clamp(0.0, double.infinity)
              : 0.0;
          
          // Predict next month's consumption based on last 3 months
          double predictedNextMonthEnergy = _predictNextMonthConsumption();
          
          // If no 3-month history, use current month projection
          if (predictedNextMonthEnergy == 0.0) {
            // Calculate average daily consumption
            double dailyAverage = 0.0;
            if (currentMonthEnergySoFar > 0 && daysElapsed > 0) {
              dailyAverage = currentMonthEnergySoFar / daysElapsed;
            } else if (_lastMonthEnergy > 0) {
              dailyAverage = _lastMonthEnergy / 30.0;
            } else {
              dailyAverage = (currentPower / 1000.0) * 24.0;
              if (dailyAverage == 0) dailyAverage = 10.0;
            }
            predictedNextMonthEnergy = dailyAverage * 30.0; // Estimate for full month
          }
          
          // Predicted bill for next month using IESCO tariff structure
          double predictedNextMonthBill = BillCalculator.calculateIESCOBill(predictedNextMonthEnergy);
          
          // Calculate current month projection (for predicted bill card)
          double dailyAverage = 0.0;
          if (currentMonthEnergySoFar > 0 && daysElapsed > 0) {
            dailyAverage = currentMonthEnergySoFar / daysElapsed;
          } else if (_lastMonthEnergy > 0) {
            dailyAverage = _lastMonthEnergy / 30.0;
          } else {
            dailyAverage = (currentPower / 1000.0) * 24.0;
            if (dailyAverage == 0) dailyAverage = 10.0;
          }
          
          double predictedEnergyRemaining = dailyAverage * daysRemaining;
          double predictedMonthlyEnergy = currentMonthEnergySoFar + predictedEnergyRemaining;
          double predictedMonthlyBill = BillCalculator.calculateIESCOBill(predictedMonthlyEnergy);
          
          // Calculate effective rate for display
          double effectiveRate = predictedMonthlyEnergy > 0 
              ? predictedMonthlyBill / predictedMonthlyEnergy 
              : 0.0;

            return SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Next Month Prediction (Based on Last 3 Months)
                  _buildNextMonthPredictionCard(
                    isDark,
                    cardColor,
                    textColor,
                    subTextColor,
                    predictedNextMonthBill,
                    predictedNextMonthEnergy,
                    _monthlyHistory,
                  ),
                  const SizedBox(height: 20),

                  // Predicted Bill (1st to 1st)
                  _buildPredictedBillCard(
                    isDark,
                    cardColor,
                    textColor,
                    subTextColor,
                    predictedMonthlyBill,
                    predictedMonthlyEnergy,
                    daysElapsed,
                    daysRemaining,
                    currentMonthEnergySoFar,
                    predictedEnergyRemaining,
                    effectiveRate,
                    firstOfNextMonth,
                    _lastMonthEnergy,
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _buildNextMonthPredictionCard(
      bool isDark,
      Color cardColor,
      Color textColor,
      Color subTextColor,
      double predictedBill,
      double predictedEnergy,
      List<Map<String, dynamic>> monthlyHistory,
      ) {
    final monthNames = ['January', 'February', 'March', 'April', 'May', 'June',
      'July', 'August', 'September', 'October', 'November', 'December'];
    final now = DateTime.now();
    final nextMonth = now.month == 12 ? 1 : now.month + 1;
    final nextMonthYear = now.month == 12 ? now.year + 1 : now.year;
    final nextMonthName = monthNames[nextMonth - 1];

    return Container(
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: isDark
              ? [const Color(0xFF2C2C2C), const Color(0xFF1E1E1E)]
              : [EnergyTheme.primaryCyan, EnergyTheme.primaryCyan.withOpacity(0.8)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: isDark
                ? Colors.black.withOpacity(0.3)
                : Colors.blue.withOpacity(0.2),
            blurRadius: 15,
            offset: const Offset(0, 5),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.white.withOpacity(0.2),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(
                  Icons.analytics_outlined,
                  color: Colors.white,
                  size: 24,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Next Month Prediction',
                      style: GoogleFonts.poppins(
                        color: Colors.white,
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    Text(
                      'Based on Last 3 Months',
                      style: GoogleFonts.poppins(
                        color: Colors.white.withOpacity(0.8),
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 24),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '$nextMonthName $nextMonthYear',
                    style: GoogleFonts.poppins(
                      color: Colors.white.withOpacity(0.9),
                      fontSize: 14,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'PKR ${predictedBill.toStringAsFixed(2)}',
                    style: GoogleFonts.poppins(
                      color: Colors.white,
                      fontSize: 32,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '${predictedEnergy.toStringAsFixed(2)} kWh',
                    style: GoogleFonts.poppins(
                      color: Colors.white.withOpacity(0.9),
                      fontSize: 14,
                    ),
                  ),
                ],
              ),
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: Colors.white.withOpacity(0.2),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: const Icon(
                  Icons.trending_up,
                  color: Colors.white,
                  size: 40,
                ),
              ),
            ],
          ),
          if (monthlyHistory.isNotEmpty) ...[
            const SizedBox(height: 24),
            Divider(color: Colors.white.withOpacity(0.2)),
            const SizedBox(height: 16),
            Text(
              'Last 3 Months History',
              style: GoogleFonts.poppins(
                color: Colors.white.withOpacity(0.9),
                fontSize: 14,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 12),
            ...monthlyHistory.reversed.map((month) {
              final monthNum = month['month'] as int;
              final yearNum = month['year'] as int;
              final energy = (month['energy'] as num).toDouble();
              final bill = (month['bill'] as num).toDouble();
              
              return Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Flexible(
                      flex: 2,
                      child: Text(
                        '${monthNames[monthNum - 1]} $yearNum',
                        style: GoogleFonts.poppins(
                          color: Colors.white.withOpacity(0.8),
                          fontSize: 13,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    Flexible(
                      flex: 3,
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          Flexible(
                            child: Text(
                              '${energy.toStringAsFixed(2)} kWh',
                              style: GoogleFonts.poppins(
                                color: Colors.white.withOpacity(0.9),
                                fontSize: 12,
                                fontWeight: FontWeight.w500,
                              ),
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.end,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text(
                              'PKR ${bill.toStringAsFixed(2)}',
                              style: GoogleFonts.poppins(
                                color: Colors.white,
                                fontSize: 12,
                                fontWeight: FontWeight.bold,
                              ),
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.end,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              );
            }).toList(),
          ] else ...[
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.white.withOpacity(0.1),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                children: [
                  Icon(Icons.info_outline, color: Colors.white.withOpacity(0.8), size: 20),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Collecting usage data. Prediction will be available after 3 months of data.',
                      style: GoogleFonts.poppins(
                        color: Colors.white.withOpacity(0.8),
                        fontSize: 11,
                        fontStyle: FontStyle.italic,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildPredictedBillCard(
      bool isDark,
      Color cardColor,
      Color textColor,
      Color subTextColor,
      double predictedMonthlyBill,
      double predictedMonthlyEnergy,
      int daysElapsed,
      int daysRemaining,
      double estimatedEnergySoFar,
      double predictedEnergyRemaining,
      double unitPrice,
      DateTime firstOfNextMonth,
      double lastMonthEnergy,
      ) {
    final monthNames = ['January', 'February', 'March', 'April', 'May', 'June',
      'July', 'August', 'September', 'October', 'November', 'December'];
    final currentMonthName = monthNames[DateTime.now().month - 1];
    final nextMonthName = monthNames[firstOfNextMonth.month - 1];
    final currentYear = DateTime.now().year;
    final nextMonthYear = firstOfNextMonth.year;

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: cardColor,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isDark ? Colors.grey.shade800 : Colors.grey.shade300,
        ),
        boxShadow: [
          BoxShadow(
            color: isDark
                ? Colors.black.withOpacity(0.2)
                : Colors.grey.withOpacity(0.1),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.trending_up, color: EnergyTheme.primaryCyan, size: 24),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  'Predicted Bill (1st to 1st)',
                  style: GoogleFonts.poppins(
                    color: textColor,
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            '$currentMonthName 1 - $nextMonthName 1, $nextMonthYear',
            style: GoogleFonts.poppins(
              color: subTextColor,
              fontSize: 12,
            ),
          ),
          const SizedBox(height: 20),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Predicted Amount',
                    style: GoogleFonts.poppins(
                      color: subTextColor,
                      fontSize: 14,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'PKR ${predictedMonthlyBill.toStringAsFixed(2)}',
                    style: GoogleFonts.poppins(
                      color: textColor,
                      fontSize: 24,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ],
              ),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: EnergyTheme.primaryCyan.withOpacity(0.1),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(
                  Icons.calendar_month,
                  color: EnergyTheme.primaryCyan,
                  size: 32,
                ),
              ),
            ],
          ),
          const SizedBox(height: 24),
          Divider(color: isDark ? Colors.grey.shade800 : Colors.grey.shade300),
          const SizedBox(height: 16),
          // Show last month's data
          if (lastMonthEnergy > 0)
            _buildPredictionRow(
              'Last Month\'s Consumption',
              '${lastMonthEnergy.toStringAsFixed(2)} kWh',
              'Based on actual usage',
              textColor,
              subTextColor,
            ),
          if (lastMonthEnergy > 0) const SizedBox(height: 12),
          // Show message if no historical data
          if (lastMonthEnergy == 0)
            Container(
              padding: const EdgeInsets.all(12),
              margin: const EdgeInsets.only(bottom: 12),
              decoration: BoxDecoration(
                color: EnergyTheme.primaryCyan.withOpacity(0.1),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: EnergyTheme.primaryCyan.withOpacity(0.3),
                  width: 1,
                ),
              ),
              child: Row(
                children: [
                  Icon(Icons.info_outline, color: EnergyTheme.primaryCyan, size: 20),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'No historical data yet. Prediction based on current usage. Tap the settings icon (⚙️) in the top right to set test data.',
                      style: GoogleFonts.poppins(
                        color: subTextColor,
                        fontSize: 11,
                        fontStyle: FontStyle.italic,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          if (lastMonthEnergy == 0) const SizedBox(height: 12),
          _buildPredictionRow(
            'Energy Consumed (Est.)',
            '${estimatedEnergySoFar.toStringAsFixed(2)} kWh',
            '$daysElapsed days',
            textColor,
            subTextColor,
          ),
          const SizedBox(height: 12),
          _buildPredictionRow(
            'Predicted Remaining',
            '${predictedEnergyRemaining.toStringAsFixed(2)} kWh',
            '$daysRemaining days',
            textColor,
            subTextColor,
          ),
          const SizedBox(height: 16),
          Divider(color: isDark ? Colors.grey.shade800 : Colors.grey.shade300),
          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Total Predicted',
                style: GoogleFonts.poppins(
                  color: textColor,
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                ),
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    '${predictedMonthlyEnergy.toStringAsFixed(2)} kWh',
                    style: GoogleFonts.poppins(
                      color: EnergyTheme.primaryCyan,
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  Text(
                    '@ PKR ${unitPrice.toStringAsFixed(0)}/kWh',
                    style: GoogleFonts.poppins(
                      color: subTextColor,
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildPredictionRow(
      String label,
      String value,
      String days,
      Color textColor,
      Color subTextColor,
      ) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
    Expanded(
    child: Column(
    crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: GoogleFonts.poppins(
            color: subTextColor,
            fontSize: 13,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          days,
          style: GoogleFonts.poppins(
            color: subTextColor,
            fontSize: 11,
            fontStyle: FontStyle.italic,
          ),
        ),
      ],
    ),
    ),
    Text(
    value,
    style: GoogleFonts.poppins(
    color: textColor,
    fontSize: 14,
    fontWeight: FontWeight.w600,
    ),
    ),
    ],
    );
    }

  // Test Data Dialog - For testing bill predictions without waiting a month
  void _showTestDataDialog(BuildContext context, bool isDark, Color cardColor, Color textColor) {
    final monthNames = ['January', 'February', 'March', 'April', 'May', 'June',
      'July', 'August', 'September', 'October', 'November', 'December'];
    final now = DateTime.now();
    
    // Create controllers for 3 months
    List<TextEditingController> controllers = [];
    List<String> monthLabels = [];
    for (int i = 2; i >= 0; i--) {
      final date = DateTime(now.year, now.month - i, 1);
      controllers.add(TextEditingController(
        text: _monthlyHistory.length > i 
            ? (_monthlyHistory[_monthlyHistory.length - 1 - i]['energy'] as num).toStringAsFixed(2)
            : ''
      ));
      monthLabels.add('${monthNames[date.month - 1]} ${date.year}');
    }
    
    showDialog(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          backgroundColor: cardColor,
          title: Text(
            'Set Test Data (Last 3 Months)',
            style: TextStyle(color: textColor, fontWeight: FontWeight.bold),
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Enter consumption (kWh) for the last 3 months:',
                  style: TextStyle(color: textColor, fontSize: 14),
                ),
                const SizedBox(height: 16),
                ...controllers.asMap().entries.map((entry) {
                  final index = entry.key;
                  final controller = entry.value;
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          monthLabels[index],
                          style: TextStyle(
                            color: textColor,
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 8),
                        TextField(
                          controller: controller,
                          keyboardType: TextInputType.numberWithOptions(decimal: true),
                          style: TextStyle(color: textColor),
                          onChanged: (value) {
                            setDialogState(() {}); // Trigger rebuild
                          },
                          decoration: InputDecoration(
                            labelText: 'Energy (kWh)',
                            labelStyle: TextStyle(color: textColor.withOpacity(0.7)),
                            border: OutlineInputBorder(
                              borderSide: BorderSide(color: EnergyTheme.primaryCyan),
                            ),
                            focusedBorder: OutlineInputBorder(
                              borderSide: BorderSide(color: EnergyTheme.primaryCyan, width: 2),
                            ),
                          ),
                        ),
                      ],
                    ),
                  );
                }).toList(),
                const SizedBox(height: 8),
                Builder(
                  builder: (context) {
                    // Calculate average and prediction
                    List<double> values = [];
                    for (var controller in controllers) {
                      double? val = double.tryParse(controller.text);
                      if (val != null && val > 0) values.add(val);
                    }
                    
                    double average = 0.0;
                    double predictedBill = 0.0;
                    if (values.length >= 3) {
                      average = values.reduce((a, b) => a + b) / values.length;
                      // Weighted average for prediction
                      double weighted = values[2] * 0.5 + values[1] * 0.3 + values[0] * 0.2;
                      predictedBill = BillCalculator.calculateIESCOBill(weighted);
                    } else if (values.isNotEmpty) {
                      average = values.reduce((a, b) => a + b) / values.length;
                      predictedBill = BillCalculator.calculateIESCOBill(average);
                    }
                    
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (values.length >= 3)
                          Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: EnergyTheme.primaryCyan.withOpacity(0.1),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Icon(Icons.info_outline, color: EnergyTheme.primaryCyan, size: 20),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        'Next Month Prediction: PKR ${predictedBill.toStringAsFixed(2)}',
                                        style: TextStyle(
                                          color: textColor,
                                          fontSize: 12,
                                          fontWeight: FontWeight.bold,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  'Average: ${average.toStringAsFixed(2)} kWh/month',
                                  style: TextStyle(
                                    color: textColor.withOpacity(0.8),
                                    fontSize: 11,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        if (values.length < 3 && values.isNotEmpty)
                          Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: Colors.orange.withOpacity(0.1),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              'Enter all 3 months for accurate prediction',
                              style: TextStyle(
                                color: textColor,
                                fontSize: 11,
                                fontStyle: FontStyle.italic,
                              ),
                            ),
                          ),
                        const SizedBox(height: 8),
                        Text(
                          'Note: This will simulate 3 months of data for bill prediction testing.',
                          style: TextStyle(
                            color: textColor.withOpacity(0.6),
                            fontSize: 12,
                            fontStyle: FontStyle.italic,
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text('Cancel', style: TextStyle(color: textColor)),
            ),
            ElevatedButton(
              onPressed: () async {
                // Parse all 3 months
                List<Map<String, dynamic>> newHistory = [];
                final now = DateTime.now();
                
                for (int i = 0; i < controllers.length; i++) {
                  double? value = double.tryParse(controllers[i].text);
                  if (value != null && value >= 0) {
                    final date = DateTime(now.year, now.month - (2 - i), 1);
                    newHistory.add({
                      'month': date.month,
                      'year': date.year,
                      'energy': value,
                      'bill': BillCalculator.calculateIESCOBill(value),
                    });
                  }
                }
                
                if (newHistory.length >= 1) {
                  final prefs = await SharedPreferences.getInstance();
                  
                  // Save history
                  await prefs.setString(_monthlyHistoryKey, jsonEncode(newHistory));
                  
                  // Save last month if available
                  if (newHistory.length >= 1) {
                    await prefs.setDouble(_lastMonthEnergyKey, newHistory.last['energy'] as double);
                  }
                  
                  setState(() {
                    _monthlyHistory = newHistory;
                    if (newHistory.isNotEmpty) {
                      _lastMonthEnergy = (newHistory.last['energy'] as num).toDouble();
                    }
                  });
                  
                  Navigator.pop(context);
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text('Test data set: ${newHistory.length} month(s)'),
                      backgroundColor: EnergyTheme.primaryCyan,
                      duration: const Duration(seconds: 2),
                    ),
                  );
                } else {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Please enter at least one valid number'),
                      backgroundColor: Colors.red,
                      duration: Duration(seconds: 2),
                    ),
                  );
                }
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: EnergyTheme.primaryCyan,
              ),
              child: const Text('Save', style: TextStyle(color: Colors.white)),
            ),
            TextButton(
              onPressed: () async {
                final prefs = await SharedPreferences.getInstance();
                await prefs.remove(_lastMonthEnergyKey);
                await prefs.remove(_energyAtMonthStartKey);
                await prefs.remove(_currentMonthStartKey);
                await prefs.remove(_lastMonthStartKey);
                await prefs.remove(_monthlyHistoryKey);
                setState(() {
                  _lastMonthEnergy = 0.0;
                  _energyAtMonthStart = 0.0;
                  _monthlyHistory = [];
                });
                Navigator.pop(context);
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('Test data cleared'),
                    backgroundColor: Colors.orange,
                    duration: Duration(seconds: 2),
                  ),
                );
              },
              child: Text('Clear All', style: TextStyle(color: Colors.red)),
            ),
          ],
        ),
      ),
    );
  }
}